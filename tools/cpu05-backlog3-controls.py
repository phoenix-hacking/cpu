#!/usr/bin/env python3
"""Revalidate all three original CPU5 checker-negative obligations."""
from __future__ import annotations
import argparse
import copy
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import sys

ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'cores/cpu05/verification/backlog3/controls'
SELF='tools/cpu05-backlog3-controls.py'
TOP='cpu05_fp_tb'
ORIGINAL='cores/cpu05/rtl/cpu05_fp_execute.sv'
MUTANT='cores/cpu05/verification/backlog3/controls/mutant/cpu05_fp_execute.sv'
OLD='result_o=result.value;'
NEW="result_o=result.value ^ ((result.flags[0] && !result.integer_result) ? 64'd1 : 64'd0);"
SOURCES=['cores/cpu05/rtl/cpu05_fp_pkg.sv',ORIGINAL,'cores/cpu05/tb/cpu05_fp_tb.sv']
PRIOR='cores/cpu05/verification/backlog2/results.json'


def module(name,file):
    spec=importlib.util.spec_from_file_location(name,ROOT/file);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);return m


small=module('cpu05_b3_controls_build','tools/cpu04-07-backlog.py')
previous=module('cpu05_b3_controls_previous','tools/cpu04-07-backlog2.py')


def sha(path):return hashlib.sha256(path.read_bytes()).hexdigest()
def rel(path):return path.relative_to(ROOT).as_posix()


def inputs():
    names=set(SOURCES+[SELF,PRIOR,'tools/cpu04-07-backlog.py','tools/cpu04-07-backlog2.py',
                      'cores/cpu05/verification/backlog3/controls/README.md'])
    names.update(rel(p) for p in (ROOT/'cores/cpu05/verification/vectors/fp').iterdir() if p.is_file())
    return {n:sha(ROOT/n) for n in sorted(names)}


def parse_positive(text):
    if re.search(r'%Fatal:|%Error:|^UVM_(?:ERROR|FATAL)',text,re.M):raise ValueError('positive FP run contains error')
    m=re.findall(r'^CPU05_FP_PASS vectors=17856 files=36 directed_checks=([0-9]+)$',text,re.M)
    if len(m)!=1 or int(m[0])<30 or len(re.findall(r'^- .*: Verilog \$finish$',text,re.M))!=1:
        raise ValueError('incomplete positive FP corpus')
    return dict(vectors=17856,files=36,directed_checks=int(m[0]))


def selected(name):return [MUTANT if n==ORIGINAL and name=='rounding' else n for n in SOURCES]


def build(name,verilator,jobs):
    receipt=OUT/(name+'-build.json');source_hashes={n:sha(ROOT/n) for n in selected(name)}
    if receipt.is_file():
        b=json.loads(receipt.read_text());binary=Path(b['generation'][b['generation'].index('--Mdir')+1])/'sim'
        if (b.get('source_hashes')==source_hashes and binary.is_file() and sha(binary)==b['binary_sha256']
            and all(sha(ROOT/b[k])==b[k+'_sha256'] for k in ('build_log','link_log'))):return binary,b
    binary,b=small.build(5,'backlog3-fp-'+name,selected(name),TOP,verilator,jobs,OUT)
    b['source_hashes']=source_hashes;receipt.write_text(json.dumps(b,indent=2)+'\n');return binary,b


def prior_controls():
    r=json.loads((ROOT/PRIOR).read_text());previous.check(5)
    arch=next(c for c in r['campaigns'] if c['stage']=='arch')
    required={x['name']:x for x in arch['controls'] if x['name'] in ('word','permission')}
    if set(required)!= {'word','permission'}:raise ValueError('missing original integer/translation controls')
    return {name:dict(log=v['log'],log_sha256=v['log_sha256'],exit_code=v['exit_code'],
                      expected_fatal=v['expected_fatal'],binary_sha256=v['binary_sha256']) for name,v in required.items()}


def run(verilator,jobs):
    OUT.mkdir(parents=True,exist_ok=True);(ROOT/MUTANT).parent.mkdir(exist_ok=True)
    original=(ROOT/ORIGINAL).read_text()
    if original.count(OLD)!=1:raise ValueError('rounding-bit mutation anchor changed')
    (ROOT/MUTANT).write_text(original.replace(OLD,NEW))
    before=inputs();prior=prior_controls();rows=[]
    for name in ('baseline','rounding'):
        binary,built=build(name,verilator,jobs);log=OUT/(name+'.log');command=[str(binary)]
        code=small.execute(command,log,timeout=1800)
        if name=='baseline':
            if code:raise ValueError('positive FP corpus failed: '+log.read_text()[-2000:])
            observed=parse_positive(log.read_text())
        else:
            small.exact_rejection(log.read_text(),code,'FP mismatch');observed=None
        rows.append(dict(name=name,build=built,command=command,exit_code=code,observed=observed,
                         log=rel(log),log_sha256=sha(log),binary_sha256=built['binary_sha256']))
        print('PASS CPU5 FP control '+name,flush=True)
    if inputs()!=before:raise ValueError('inputs changed during execution')
    r=dict(schema_version=1,cpu=5,status='pass',source_hashes=before,runs=rows,prior_controls=prior,
           mutation=dict(source=ORIGINAL,path=MUTANT,old=OLD,new=NEW,sha256=sha(ROOT/MUTANT)),
           cells={'word_sign_extension_rejected':1,'stale_tlb_permission_rejected':1,'fp_rounding_bit_rejected':1},
           defined=3,unhit=[],functional_coverage_from_negatives=False,verification_closure='not_claimed')
    r['artifact_hashes']=artifacts(r);(OUT/'results.json').write_text(json.dumps(r,indent=2,sort_keys=True)+'\n');check(r)


def artifacts(r):
    names={MUTANT}
    for row in r['runs']:
        names.update((row['log'],row['build']['build_log'],row['build']['link_log'],rel(OUT/(row['name']+'-build.json'))))
    return {n:sha(ROOT/n) for n in sorted(names)}


def check(r=None):
    if r is None:r=json.loads((OUT/'results.json').read_text())
    if r['status']!='pass' or r['cpu']!=5 or r['source_hashes']!=inputs():raise ValueError('stale control sources')
    if r['prior_controls']!=prior_controls():raise ValueError('missing/replaced prior checker outcomes')
    original=(ROOT/ORIGINAL).read_text()
    if original.count(OLD)!=1 or (ROOT/MUTANT).read_text()!=original.replace(OLD,NEW):raise ValueError('wrong retained RTL control')
    if r['mutation']!=dict(source=ORIGINAL,path=MUTANT,old=OLD,new=NEW,sha256=sha(ROOT/MUTANT)):raise ValueError('wrong mutation metadata')
    if [row['name'] for row in r['runs']]!=['baseline','rounding']:raise ValueError('wrong control run inventory')
    for row in r['runs']:
        name=row['name'];b=row['build'];cmd=b['generation'];directory=Path(cmd[cmd.index('--Mdir')+1])
        expected=[cmd[0],'--cc','--exe','--main','--timing','--assert','-Wall','-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM',
                  '-Wno-PINCONNECTEMPTY','--output-split-cfuncs','500','--output-groups','16','--top-module',TOP,
                  *selected(name),'--Mdir',str(directory),'-o','sim']
        if cmd!=expected or not directory.is_absolute() or not str(directory).endswith('/build/cpu05/backlog/backlog3-fp-'+name):
            raise ValueError('wrong compiler top/source/configuration')
        link=b['compilation']
        if link!=['make','-C',str(directory),'-f','V'+TOP+'.mk','-j',link[6],'OPT_FAST=-O0','OPT_SLOW=-O0','CXXFLAGS=-std=c++20'] or int(link[6])<1:
            raise ValueError('wrong link command')
        if b['source_hashes']!={n:sha(ROOT/n) for n in selected(name)} or not re.fullmatch('[0-9a-f]{64}',b['binary_sha256']):
            raise ValueError('wrong build input binding')
        if json.loads((OUT/(name+'-build.json')).read_text())!=b:raise ValueError('substituted build receipt')
        for k in ('build_log','link_log'):
            suffix='build' if k=='build_log' else 'link'
            if b[k]!=rel(OUT/('backlog3-fp-'+name+'-'+suffix+'.log')) or sha(ROOT/b[k])!=b[k+'_sha256']:
                raise ValueError('changed build log')
        log=OUT/(name+'.log')
        if row['command']!=[str(directory/'sim')] or row['binary_sha256']!=b['binary_sha256'] or row['log']!=rel(log) or row['log_sha256']!=sha(log):
            raise ValueError('run provenance mismatch')
        if name=='baseline':
            if row['exit_code']!=0 or row['observed']!=parse_positive(log.read_text()):raise ValueError('wrong positive outcome')
        else:
            small.exact_rejection(log.read_text(),row['exit_code'],'FP mismatch')
            if row['observed'] is not None:raise ValueError('negative run claimed functional coverage')
    if r['artifact_hashes']!=artifacts(r):raise ValueError('changed control artifacts')
    if r['cells']!={'word_sign_extension_rejected':1,'stale_tlb_permission_rejected':1,'fp_rounding_bit_rejected':1} or r['defined']!=3 or r['unhit'] or r['functional_coverage_from_negatives'] is not False:
        raise ValueError('wrong checker-obligation accounting')
    print('PASS CPU5 original checker obligations: word sign, stale TLB permission, FP rounding bit')
    return r


def self_test():
    original=check();count=0
    for field in ('status','source_hashes','prior_controls','mutation','runs','cells','artifact_hashes','functional_coverage_from_negatives'):
        damaged=copy.deepcopy(original);damaged[field]=None
        try:check(damaged)
        except (ValueError,TypeError,KeyError):count+=1
        else:raise ValueError('damaged control record accepted')
    for name,value in [('exit_code',0),('observed',{'invented':1}),('binary_sha256','0'*64),('command',['false'])]:
        damaged=copy.deepcopy(original);damaged['runs'][1][name]=value
        try:check(damaged)
        except (ValueError,TypeError,KeyError):count+=1
        else:raise ValueError('damaged negative outcome accepted')
    print(f'PASS CPU5 control-evidence negative tests={count}')


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','check','self-test'])
    p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));p.add_argument('--jobs',type=int,default=1);a=p.parse_args()
    try:
        if a.action=='run':run(a.verilator,a.jobs)
        elif a.action=='check':check()
        else:self_test()
    except (OSError,ValueError,KeyError,TypeError) as error:raise SystemExit('FAIL CPU5 checker obligations: '+str(error)) from error
