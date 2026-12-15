#!/usr/bin/env python3
"""Reach the unchanged six-owner drain witness at its terminal formal step.

This is an existential witness, not a replacement for universal fair progress.
Only solver and query scheduling differ from the original incremental cover.
"""
from __future__ import annotations
import argparse,copy,gzip,importlib.util,json,re,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve()
spec=importlib.util.spec_from_file_location('cpu10_frozen_reach',ROOT/'tools/cpu10-backlog7-formal-reach.py');reach=importlib.util.module_from_spec(spec);spec.loader.exec_module(reach)
base=reach.base;OUT=base.OUT/'drain';BUILD=base.BUILD/'drain';read,write,sha,digest,rel=base.read,base.write,base.sha,base.digest,base.rel
NAME='cover-14-six-owner-drain';S=reach.SPECS[14]
def inputs():return reach.inputs()|{rel(SELF):sha(SELF)}
def model():
    raw=gzip.decompress((reach.WIT/'cover-14.smt2.gz').read_bytes());original=gzip.decompress((reach.WIT/'reach.smt2.gz').read_bytes()).decode()
    if raw.decode()!=reach.project_cover(original,14):raise ValueError('Drain changed the original source witness/transition')
    schedule=reach.WIT/(NAME+'.smtc')
    if schedule.read_text()!=reach.schedule(S):raise ValueError('Drain changed the original input-only service schedule')
    return raw,{'path':rel(BUILD/'cover-14.smt2'),'sha256':digest(raw),'bytes':len(raw),
      'archive':rel(reach.WIT/'cover-14.smt2.gz'),'archive_sha256':sha(reach.WIT/'cover-14.smt2.gz'),
      'schedule':rel(schedule),'schedule_sha256':sha(schedule)}
def command():
    return [rel(base.PYTHON),rel(base.TOOL/'yosys-smtbmc'),'-s','z3','--unroll','--logic','QF_BV','--presat','--noprogress','--timeout','240',
      '-c','-t','18:19','--smtc',rel(reach.WIT/(NAME+'.smtc')),'--dump-vcd',rel(OUT/(NAME+'-%.vcd')),rel(BUILD/'cover-14.smt2')]
def observations(path):
    scopes=[];ids={};values={};rows=[];timestamp=None
    wanted={'rst':1,'sent':4,'retired':4,'empty':1,'witness':20}
    def record():
        if timestamp is not None and timestamp%10==0 and set(values)==set(wanted):rows.append({'step':timestamp//10,**values})
    for line in Path(path).read_text().splitlines():
        t=line.split()
        if not t:continue
        if t[0]=='$scope':scopes.append(t[2])
        elif t[0]=='$upscope':scopes.pop()
        elif t[0]=='$var' and scopes==['cpu10_backlog7_reach'] and t[4] in wanted:
            if int(t[2])!=wanted[t[4]]:raise ValueError('Drain observation layout changed')
            ids[t[3]]=t[4]
        elif t[0].startswith('#'):record();timestamp=int(t[0][1:])
        elif len(t)==2 and t[0].startswith('b') and t[1] in ids and set(t[0][1:])<={'0','1'}:values[ids[t[1]]]=int(t[0][1:],2)
    record()
    if not rows or rows[0]['rst']!=0 or not any(r['rst']==1 and r['sent']==6 and r['retired']==6 and r['empty']==1 and r['witness']&(1<<14) for r in rows):raise ValueError('No actual cold-reset six-owner drain trace')
    return rows
def check(data=None,quiet=False):
    d=read(OUT/'result.json') if data is None else data;raw,frozen=model();log=OUT/(NAME+'.log');text=log.read_text()
    if d.get('name')!=NAME or d.get('kind')!='cover' or d.get('command')!=command() or d.get('exit_code')!=0:raise ValueError('Wrong terminal-step cover invocation/result')
    if d.get('source_hashes')!=inputs() or d.get('input_before')!=frozen or d.get('input_after')!=frozen or d.get('log_sha256')!=sha(log):raise ValueError('Changed frozen drain evidence')
    if not text.startswith('COMMAND '+json.dumps(command())+'\nINPUT '+json.dumps(frozen,sort_keys=True)+'\n') or 'Solver: z3' not in text:raise ValueError('Unbound drain solver log')
    if re.search(r'Traceback|BrokenPipe|Unexpected|timed out|Unreached cover|Assumptions are unsatisfiable',text,re.I) or text.count('Status: PASSED')!=1 or text.count('Reached cover statement in step 18')!=1 or 'Status: FAILED' in text:raise ValueError('Incomplete/vacuous terminal drain witness')
    paths=sorted(OUT.glob(NAME+'-*.vcd'))
    if len(paths)!=1 or d.get('witness_hashes')!={rel(p):sha(p) for p in paths} or reach.witness_mask(paths[0])&(1<<14)==0:raise ValueError('Missing original six-owner witness')
    if d.get('trace')!=observations(paths[0]) or d.get('solver_version')!='Z3 version 4.15.4 - 64 bit':raise ValueError('Changed drain trace/tool identity')
    if not quiet:print('PASS CPU10 original six-owner drain: actual reset, six accepted/retired owners, empty queue and source witness reached at step18')
    return d
def run():
    OUT.mkdir(parents=True,exist_ok=True);BUILD.mkdir(parents=True,exist_ok=True);raw,frozen=model();p=BUILD/'cover-14.smt2';p.write_bytes(raw)
    before=inputs();cmd=command();log=OUT/(NAME+'.log');start=base.now()
    for w in OUT.glob(NAME+'-*.vcd'):w.unlink()
    with log.open('w') as f:
        f.write('COMMAND '+json.dumps(cmd)+'\nINPUT '+json.dumps(frozen,sort_keys=True)+'\n');f.flush()
        r=subprocess.run(cmd,cwd=ROOT,env=base.environment(),stdout=f,stderr=subprocess.STDOUT,timeout=280)
    if p.read_bytes()!=raw or inputs()!=before:raise ValueError('Drain source/model changed during solving')
    paths=sorted(OUT.glob(NAME+'-*.vcd'))
    d={'name':NAME,'kind':'cover','model':'cover-14','command':cmd,'exit_code':r.returncode,'source_hashes':before,'input_before':frozen,'input_after':frozen,
      'log_sha256':sha(log),'started_utc':start,'finished_utc':base.now(),'witness_hashes':{rel(w):sha(w) for w in paths},
      'solver_version':subprocess.check_output([str(base.TOOL/'bin/z3'),'--version'],text=True).strip(),'solver_sha256':sha(base.TOOL/'bin/z3'),
      'trace':observations(paths[0]) if paths else []}
    write(OUT/'result.json',d);check(d)
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','check']);a=p.parse_args()
    if a.action=='run':run()
    else:check()
