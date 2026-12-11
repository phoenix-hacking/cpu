#!/usr/bin/env python3
"""Native CPU15 architectural control-boundary qualification; no graduation claim."""
from __future__ import annotations
import argparse
import gzip
import hashlib
import importlib.util
import json
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
ROOT=Path(__file__).resolve().parents[4]
BASE=Path(__file__).resolve().parent
BUILD=ROOT/'build/cpu15-control-completion'
MANIFEST=BASE/'sources.json'
EVIDENCE=BASE/'evidence.json'
ARCHIVE=BASE/'evidence-run.zip'
def module(name,path):
    spec=importlib.util.spec_from_file_location(name,path);value=importlib.util.module_from_spec(spec)
    sys.modules[name]=value;spec.loader.exec_module(value);return value
prior=module('control_prior',ROOT/'cores/cpu15/verification/run-wave1.py')
native=module('control_native',ROOT/'tools/cpu14-wave3.py')
require,sha,read,save=prior.require,prior.sha,prior.read,prior.save
rel=lambda p:Path(p).relative_to(ROOT).as_posix()
LOADED={Path(__file__):sha(Path(__file__)),**{Path(x.__file__):sha(Path(x.__file__)) for x in (prior,native,prior.cov)}}
def manifest():
    m=read(MANIFEST)
    require(m['schema_version']==1 and m['cpu']==15 and m['stage_graduation']=='open','Wrong control manifest')
    require(m['scope']=='architectural_context_invalidation_and_static_disable','Changed finite scope')
    require(m['seeds']==[1,42] and m['coverage']=={'ordinary':24,'illegal':2},'Changed execution inventory')
    require(len(m['sources'])==len(set(m['sources'])) and m['sources'],'Empty or duplicated source set')
    return m
def inputs(m):
    require(all(sha(p)==v for p,v in LOADED.items()) and read(MANIFEST)==m,'Loaded qualification code/manifest changed')
    paths=set(m['sources'])|{rel(MANIFEST),rel(Path(__file__)),rel(BASE/'README.md'),rel(BASE/'test_runner.py'),
        'cores/cpu15/verification/run-wave1.py','cores/cpu15/verification/wave1-toolchain.json',
        'tools/cpu14-wave3.py','tools/cpu14-inherited-coverage.py','cores/cpu15/verification/wave3/evidence.json'}
    old=read(ROOT/'cores/cpu15/verification/wave3/evidence.json')['source_hashes']
    for name in set(m['sources'])&set(old):
        require(sha(ROOT/name)==old[name],'Previously qualified shared source changed: '+name)
    for name in paths:
        require(not Path(name).is_absolute() and '..' not in Path(name).parts and (ROOT/name).is_file(),'Invalid source path')
    return {name:sha(ROOT/name) for name in sorted(paths)}
def commands(m,name,tool,workspace=None,materialize=False):
    workspace=str(ROOT) if workspace is None else workspace
    sources=list(m['sources']);mutation=None
    if name=='missing-context-flush':
        spec=m['mutation'];p=ROOT/spec['source'];original=p.read_text()
        require(spec['source'] in sources and original.count(spec['old'])==1 and spec['old']!=spec['new'],'Ambiguous RTL mutation')
        changed=original.replace(spec['old'],spec['new']);dest=BUILD/'variants'/name/p.name
        if materialize:
            dest.parent.mkdir(parents=True,exist_ok=True);dest.write_text(changed)
        sources[sources.index(spec['source'])]=rel(dest)
        mutation={**spec,'original_sha256':sha(p),'variant':rel(dest),'variant_sha256':hashlib.sha256(changed.encode()).hexdigest()}
    directory=Path(workspace)/rel(BUILD/'obj'/name)
    generate=[tool['compiler'],'--cc','--exe','--main','--timing','--assert','--coverage-user',
        '--output-split-cfuncs','500','--unroll-count','4','--output-groups','16','--output-groups-size','8388608',
        '-Wall','-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-PINCONNECTEMPTY',*sources,
        '--top-module',m['top'],'--Mdir',str(directory),'-o','cpu15_control']
    link=['make','-C',str(directory),'-f','V'+m['top']+'.mk','-j','1','CXX='+tool['host_compiler_path'],
        'LINK='+tool['host_compiler_path'],'OPT_FAST=-O0','OPT_SLOW=-O0',
        'CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384']
    return sources,mutation,generate,link

def build(m,name):
    tool=prior.tools();sources,mutation,generate,link=commands(m,name,tool,materialize=True)
    before=inputs(m)
    identity={'sources':{p:sha(ROOT/p) for p in sources},'source_order':sources,'tool':tool,
        'mutation':mutation,'generate':generate,'link':link}
    receipt=BUILD/'builds'/(name+'.json');binary=BUILD/'obj'/name/'cpu15_control'
    if receipt.is_file() and binary.is_file():
        old=read(receipt)
        if old.get('identity')==identity and old.get('binary_sha256')==sha(binary) and all(
            old[k]['exit_code']==0 and not old[k]['timed_out'] and
            sha(ROOT/old[k]['log'])==old[k]['log_sha256'] for k in ('generate','link')):
            print('CPU15_CTL_BUILD_CURRENT '+name,flush=True);return old
    if binary.parent.exists():shutil.rmtree(binary.parent)
    binary.parent.mkdir(parents=True)
    print('CPU15_CTL_BUILD '+name,flush=True)
    generation=native.execute(generate,BUILD/'logs'/(name+'-generate.log'),900)
    require(generation['exit_code']==0 and not generation['timed_out'],'Verilator generation failed: '+generation['log'])
    linked=native.execute(link,BUILD/'logs'/(name+'-link.log'),3600)
    require(linked['exit_code']==0 and not linked['timed_out'] and binary.is_file(),'C++ build failed: '+linked['log'])
    require(before==inputs(m) and prior.tools()==tool,'Build sources/tools changed')
    row={'name':name,'workspace':str(ROOT),'identity':identity,'binary':rel(binary),'binary_sha256':sha(binary),
        'generate':generation,'link':linked}
    save(receipt,row);return row

def fields(line,prefix):
    require(line.startswith(prefix+' '),'Missing metric envelope')
    entries=line[len(prefix)+1:].split()
    require(entries and all(re.fullmatch(r'[a-z][a-z0-9_]*=[0-9]+',s) for s in entries),'Malformed metrics')
    result={k:int(v) for k,v in (s.split('=') for s in entries)}
    require(len(result)==len(entries),'Duplicate metric');return result

def outcome(text,seed,negative=False):
    lines=text.splitlines();begin=[s for s in lines if s.startswith('CPU15_CTL_BEGIN ')]
    require(len(begin)==1 and fields(begin[0],'CPU15_CTL_BEGIN')=={'seed':seed,'width':6},'Wrong run identity')
    require(not re.search(r'TIMEOUT|Segmentation fault|AddressSanitizer|runtime error:|%Warning',text),'Unexpected diagnostic')
    passes=[s for s in lines if re.search(r'\bCPU15_[A-Z0-9_]+_PASS\b',s)]
    errors=[s for s in lines if re.search('%Fatal:|%Error:',s)]
    if negative:
        require(not passes,'Negative printed positive completion')
        pattern=r'^\[([0-9]+)\] %Fatal: (cores/cpu15/verification/control-completion/cpu15_control_completion_tb.sv|cpu15_control_completion_tb.sv):([0-9]+): Assertion failed in [^:]+: CPU15_CTL_CONTEXT_LOOKUP(?: .*)?$'
        fatal=[re.fullmatch(pattern,s) for s in errors];fatal=[s for s in fatal if s]
        require(len(fatal)==1 and text.count('CPU15_CTL_CONTEXT_LOOKUP')==1,'Wrong or ambiguous exact independent negative')
        f=fatal[0]
        require(errors==[f.group(0),'%Error: cores/cpu15/verification/control-completion/cpu15_control_completion_tb.sv:'+f.group(3)+': Verilog $stop'],'Unrelated failure in negative')
        require(lines.index(begin[0])<lines.index(f.group(0)),'Negative preceded run')
        return {'fatal_id':'CPU15_CTL_CONTEXT_LOOKUP','tick':int(f.group(1)),'checker_source':'cores/cpu15/verification/control-completion/cpu15_control_completion_tb.sv','checker_line':int(f.group(3))}
    require(not errors and len(passes)==1 and passes[0].startswith('CPU15_CTL_PASS '),'Missing clean positive completion')
    require(lines.index(begin[0])<lines.index(passes[0]),'Completion precedes run')
    require(all(lines.index(begin[0])<i<lines.index(passes[0]) for i,s in enumerate(lines) if s.startswith('CPU15_CTL_CASE ')),
        'Case lies outside execution envelope')
    observed=fields(passes[0],'CPU15_CTL_PASS')
    require(set(observed)=={'cases','cycles','checks','records','comparisons','predictions','uses','trains','coverage_hit','coverage_defined'},'Changed total metrics')
    require(observed['cases']==14 and observed['coverage_hit']==observed['coverage_defined']==24 and observed['predictions']==8 and observed['trains']==35,'Wrong finite coverage or mechanism totals')
    cases=[fields(s,'CPU15_CTL_CASE') for s in lines if s.startswith('CPU15_CTL_CASE ')]
    require(len(cases)==14,'Missing or extra cases')
    for index,row in enumerate(cases):
        require(set(row)=={'case','profile','enabled','records','checks','cycles','before_predictions','after_predictions','uses','trains','data_reads','stores'},'Changed case metrics')
        require(row['case']==index and row['profile']==index//2 and row['enabled']==index%2,'Changed case order')
        require(row['before_predictions']==index%2 and row['after_predictions']==int(index==1) and row['trains']==5*(index%2) and row['data_reads']==3 and row['stores']==2,'Wrong boundary mechanism or memory population')
        require(row['checks']>100 and row['records']>=25 and row['cycles']>0,'Vacuous boundary run')
        require((row['uses']>=1) if index%2 else row['uses']==0,'Wrong real consumer population')
        if index%2:require(row['records']==cases[index-1]['records'],'Ablation record count differs')
    for name in ('cycles','checks','records','uses','trains'):
        # Final global coverage check contributes one assertion.
        require(sum(c[name] for c in cases)+(1 if name=='checks' else 0)==observed[name],'Case totals disagree: '+name)
    require(sum(c['records'] for c in cases if c['enabled'])==observed['comparisons'],'Ablation comparison total differs')
    return {'totals':observed,'cases':cases}

def execute(m,name,seed):
    built=build(m,name);negative=name=='missing-context-flush';before=inputs(m)
    label=name+'-'+str(seed);coverage=BUILD/'coverage'/(label+'.dat');coverage.parent.mkdir(parents=True,exist_ok=True)
    coverage.unlink(missing_ok=True)
    command=[str(ROOT/built['binary']),'+SEED='+str(seed)]
    if not negative:command.append('+verilator+coverage+file+'+str(coverage))
    run=native.execute(command,BUILD/'logs'/(label+'.log'),600)
    require(not run['timed_out'] and run['exit_code'] in ((1,-6) if negative else (0,)),'Unexpected native exit: '+label)
    result=outcome((ROOT/run['log']).read_text(),seed,negative)
    cov=None
    if not negative:
        require(coverage.is_file(),'Missing native coverage');raw=coverage.read_bytes();cov=prior.coverage(raw,m,str(ROOT))
        require(len(cov['functional']['ordinary'])==24 and len(cov['functional']['illegal'])==2 and not cov['functional']['ignore'] and
            all(v>0 for v in cov['functional']['ordinary'].values()) and not any(cov['functional']['illegal'].values()),'Unclosed or illegal native coverage')
        target=coverage.with_suffix('.dat.gz');target.write_bytes(gzip.compress(raw,mtime=0));cov.update({'path':rel(target),'sha256':sha(target)})
    require(before==inputs(m),'Run inputs changed')
    record={'name':name,'seed':seed,'source_hashes':before,'build_receipt_sha256':sha(BUILD/'builds'/(name+'.json')),
        'binary_sha256':built['binary_sha256'],'execution':run,'observations':result,'coverage':cov}
    save(BUILD/'receipts'/(label+'.json'),record);print('CPU15_CTL_RUN_PASS '+label,flush=True)

def collect(m,root=ROOT):
    before=inputs(m);paths=set();builds={};observations={};counters=0
    get=lambda name:root/name
    anchor=read(get(rel(BUILD/'builds/core.json')))
    workspace=anchor['workspace'];tool=anchor['identity']['tool']
    require(isinstance(workspace,str) and PurePosixPath(workspace).is_absolute() and
        PurePosixPath(workspace).as_posix()==workspace and '..' not in PurePosixPath(workspace).parts,'Noncanonical execution workspace')
    prior.validate_tools(tool,workspace)
    for name in ('core','missing-context-flush'):
        p=rel(BUILD/'builds'/(name+'.json'));row=read(get(p));paths.add(p)
        require(row['workspace']==workspace and row['name']==name and row['identity']['tool']==tool,'Wrong build identity')
        sources,mutation,generate,link=commands(m,name,tool,workspace)
        expected_sources={s:mutation['variant_sha256'] if mutation and s==mutation['variant'] else sha(ROOT/s) for s in sources}
        require(row['identity']=={'sources':expected_sources,'source_order':sources,'tool':tool,
            'mutation':mutation,'generate':generate,'link':link},'Changed sources/tools/build recipe')
        binary=row['binary'];require(binary==rel(BUILD/'obj'/name/'cpu15_control') and sha(get(binary))==row['binary_sha256'] and get(binary).read_bytes()[:4]==b'\x7fELF','Changed native binary');paths.add(binary)
        if mutation:require(sha(get(mutation['variant']))==mutation['variant_sha256'],'Changed real RTL mutant');paths.add(mutation['variant'])
        for key,command in (('generate',generate),('link',link)):
            r=row[key];require(r['command']==command and r['exit_code']==0 and not r['timed_out'] and sha(get(r['log']))==r['log_sha256'],'Changed compiler record');paths.add(r['log'])
        builds[name]=row
    for name,seed in (('core',1),('core',42),('missing-context-flush',1)):
        label=name+'-'+str(seed);p=rel(BUILD/'receipts'/(label+'.json'));row=read(get(p));paths.add(p)
        require(row['name']==name and row['seed']==seed and row['source_hashes']==before and row['build_receipt_sha256']==sha(get(rel(BUILD/'builds'/(name+'.json')))) and row['binary_sha256']==builds[name]['binary_sha256'],'Changed native run binding')
        r=row['execution'];coverage=BUILD/'coverage'/(label+'.dat');negative=name!='core'
        command=[str(Path(workspace)/builds[name]['binary']),'+SEED='+str(seed)]
        if not negative:command.append('+verilator+coverage+file+'+str(Path(workspace)/rel(coverage)))
        require(r['command']==command and not r['timed_out'] and r['exit_code'] in ((1,-6) if negative else (0,)) and sha(get(r['log']))==r['log_sha256'],'Changed native invocation')
        actual=outcome(get(r['log']).read_text(),seed,negative);require(actual==row['observations'],'Changed native outcome')
        observations[label]=actual;paths.add(r['log'])
        if negative:require(row['coverage'] is None,'Negative credited coverage')
        else:
            info=row['coverage'];require(info['path']==rel(coverage)+'.gz' and sha(get(info['path']))==info['sha256'],'Changed coverage bytes')
            actual_cov=prior.coverage(gzip.decompress(get(info['path']).read_bytes()),m,workspace)
            require(actual_cov=={k:v for k,v in info.items() if k not in ('path','sha256')},'Changed native counters');paths.add(info['path']);counters+=info['counters']
    return {'schema_version':1,'cpu':15,'scope':m['scope'],'status':'pass','stage_graduation':'open','verification_closure':'not_claimed','source_hashes':before,
        'builds':2,'positive_runs':2,'negative_runs':1,'native_databases':2,'native_counters':counters,'observations':observations,
        'artifacts':{p:{'sha256':sha(get(p)),'bytes':get(p).stat().st_size} for p in sorted(paths)}}
def publish(m):
    record=collect(m)
    with zipfile.ZipFile(ARCHIVE,'w',zipfile.ZIP_DEFLATED,compresslevel=9) as z:
        for p in record['artifacts']:z.write(ROOT/p,p)
    record['archive']={'path':rel(ARCHIVE),'sha256':sha(ARCHIVE),'bytes':ARCHIVE.stat().st_size}
    save(EVIDENCE,record);validate(m)
def validate(m):
    record=read(EVIDENCE);require(record['archive']=={'path':rel(ARCHIVE),'sha256':sha(ARCHIVE),'bytes':ARCHIVE.stat().st_size},'Changed evidence archive')
    with tempfile.TemporaryDirectory(prefix='cpu15-control-audit-') as directory:
        root=Path(directory)
        with zipfile.ZipFile(ARCHIVE) as z:
            require(len(z.namelist())==len(set(z.namelist())) and set(z.namelist())==set(record['artifacts']),'Changed archive membership')
            require(len(z.namelist())<=64 and sum(e.file_size for e in z.infolist())<256*1024*1024,'Oversized archive inventory')
            for entry in z.infolist():
                require(not entry.flag_bits&1 and ((entry.external_attr>>16)&0o170000) in (0,0o100000),'Nonregular or encrypted archive entry')
                require(not entry.is_dir() and not Path(entry.filename).is_absolute() and '..' not in Path(entry.filename).parts and entry.file_size<64*1024*1024,'Unsafe archive entry')
                data=z.read(entry);expected=record['artifacts'][entry.filename]
                require(expected=={'sha256':hashlib.sha256(data).hexdigest(),'bytes':len(data)},'Altered archive artifact')
                p=root/entry.filename;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(data)
        actual=collect(m,root);require(set(record)==set(actual)|{'archive'} and all(record[k]==v for k,v in actual.items()),'Altered qualification claim')
    print('CPU15_CTL_ARCHIVE_PASS stage_graduation=open',flush=True)
def main():
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('action',choices=('build','test','run','publish','validate'))
    parser.add_argument('--only',choices=('core','missing-context-flush'));parser.add_argument('--jobs',type=int,choices=(1,),default=1)
    args=parser.parse_args();m=manifest()
    if args.action=='build':
        for name in ([args.only] if args.only else ['core','missing-context-flush']):build(m,name)
    if args.action in ('test','run'):
        for name,seed in (('core',1),('core',42),('missing-context-flush',1)):
            if args.only is None or args.only==name:execute(m,name,seed)
    if args.action in ('publish','run'):publish(m)
    if args.action=='validate':validate(m)
if __name__=='__main__':
    try:main()
    except (ValueError,KeyError,OSError,native.Failure,zipfile.BadZipFile) as e:
        print('CPU15_CTL_REJECT '+str(e),file=sys.stderr);sys.exit(1)
