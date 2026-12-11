#!/usr/bin/env python3
"""Execute the actual CPU15 policy core confidence and capacity product."""
from __future__ import annotations
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path, PurePosixPath
import re
import shutil
import sys
import tempfile
import zipfile
ROOT=Path(__file__).resolve().parents[4]
BASE=Path(__file__).resolve().parent
BUILD=ROOT/'build/cpu15-confidence'
CERT=BASE/'evidence.json'
ARCHIVE=BASE/'evidence-run.zip'
TOP='cpu15_confidence_tb'
def module(name,path):
    spec=importlib.util.spec_from_file_location(name,path);value=importlib.util.module_from_spec(spec)
    sys.modules[name]=value;spec.loader.exec_module(value);return value
prior=module('confidence_prior',ROOT/'cores/cpu15/verification/run-wave1.py')
native=module('confidence_native',ROOT/'tools/cpu14-wave3.py')
require,sha,read,save=prior.require,prior.sha,prior.read,prior.save
rel=lambda p:Path(p).relative_to(ROOT).as_posix()
LOADED={p:sha(p) for p in (Path(__file__),Path(prior.__file__),Path(native.__file__),Path(prior.cov.__file__))}
def manifest():
    m=read(BASE/'sources.json')
    configs=[{'name':f'e{e}-t{t}','parameters':{'WIDTH':6,'PRED_ENTRIES':e,'PRED_THRESHOLD':t}}
             for e in (1,4,16) for t in (1,2,3)]
    require(m['schema_version']==1 and m['cpu']==15 and m['scope']=='integrated_confidence_capacity_threshold_matrix'
       and m['stage_graduation']=='open' and m['top']==TOP,'Changed confidence contract')
    require(m['configurations']==configs and m['seeds']==[1,42],'Changed declared parameter/seed matrix')
    require(m['sources'] and len(m['sources'])==len(set(m['sources'])),'Missing/duplicate source')
    require(m['mutation']['fatal_id']=='CPU15_CONF_CONFIDENCE','Changed negative identity')
    return m

def inputs(m):
    require(all(sha(p)==h for p,h in LOADED.items()),'Loaded qualification source changed')
    names=set(m['sources'])|{rel(p) for p in LOADED}|{rel(p) for p in BASE.iterdir() if p.suffix in ('.py','.md')}
    names|={rel(BASE/'sources.json'),'cores/cpu15/verification/wave1-toolchain.json'}
    for name in names:
        require(not Path(name).is_absolute() and '..' not in Path(name).parts and (ROOT/name).is_file(),'Unsafe/missing input')
    return {name:sha(ROOT/name) for name in sorted(names)}

def config(m,name):
    return next(row for row in m['configurations'] if row['name']==('e16-t2' if name=='wrap-negative' else name))

def commands(m,name,tool,workspace,jobs=1,materialize=False):
    sources=list(m['sources']);mutation=None
    if name=='wrap-negative':
        mutation=dict(m['mutation']);p=ROOT/mutation['source'];original=p.read_text()
        require(original.count(mutation['old'])==1 and mutation['old']!=mutation['new'],'Mutation is ambiguous/no-op')
        changed=original.replace(mutation['old'],mutation['new']);target=BUILD/'variants'/p.name
        if materialize:target.parent.mkdir(parents=True,exist_ok=True);target.write_text(changed)
        mutation.update(original_sha256=sha(p),variant=rel(target),variant_sha256=hashlib.sha256(changed.encode()).hexdigest())
        sources[sources.index(mutation['source'])]=rel(target)
    parameters=config(m,name)['parameters']
    directory=Path('/tmp')/('cpu15-confidence-'+hashlib.sha256(workspace.encode()).hexdigest()[:16])/name
    generate=[tool['compiler'],'--cc','--exe','--main','--timing','--assert',
       '--output-split-cfuncs','500','--unroll-count','4','--output-groups','16','--output-groups-size','8388608',
       '-Wall','-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-PINCONNECTEMPTY',
       *['-G'+k+'='+str(v) for k,v in sorted(parameters.items())],*sources,'--top-module',TOP,'--Mdir',str(directory),'-o','cpu15_confidence']
    link=['make','-C',str(directory),'-f','V'+TOP+'.mk','-j',str(jobs),'CXX='+tool['host_compiler_path'],
       'LINK='+tool['host_compiler_path'],'OPT_FAST=-O1','OPT_SLOW=-O0','CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384']
    return sources,mutation,generate,link

def build(m,name,jobs):
    tool=prior.tools();sources,mutation,generation,link=commands(m,name,tool,str(ROOT),jobs,True)
    before=inputs(m);binary=BUILD/'obj'/name/'cpu15_confidence';receipt=BUILD/'builds'/(name+'.json')
    identity={'sources':{p:sha(ROOT/p) for p in sources},'source_order':sources,'tool':tool,'mutation':mutation,
       'configuration':config(m,name)['parameters'],'generate':generation,'link':link}
    if receipt.exists() and binary.exists():
        old=read(receipt)
        if old.get('identity')==identity and old.get('binary_sha256')==sha(binary) and all(
           old[k]['exit_code']==0 and not old[k]['timed_out'] and sha(ROOT/old[k]['log'])==old[k]['log_sha256'] for k in ('generate','link')):
            print('CPU15_CONF_BUILD_CURRENT '+name,flush=True);return old
    directory=Path(generation[generation.index('--Mdir')+1])
    if directory.exists():shutil.rmtree(directory)
    directory.mkdir(parents=True)
    binary.parent.mkdir(parents=True,exist_ok=True)
    print('CPU15_CONF_BUILD '+name,flush=True)
    gen=native.execute(generation,BUILD/'logs'/(name+'-generate.log'),900)
    require(gen['exit_code']==0 and not gen['timed_out'],'Generation failed: '+gen['log'])
    linked=native.execute(link,BUILD/'logs'/(name+'-link.log'),3600)
    require(linked['exit_code']==0 and not linked['timed_out'] and (directory/binary.name).is_file(),'Compile failed: '+linked['log'])
    shutil.copy2(directory/binary.name,binary)
    require(before==inputs(m) and tool==prior.tools(),'Sources/tools changed while building')
    row={'name':name,'workspace':str(ROOT),'jobs':jobs,'identity':identity,'binary':rel(binary),
       'binary_sha256':sha(binary),'generate':gen,'link':linked};save(receipt,row)
    # Binaries and receipts are retained. Compiler intermediates are reproducible.
    shutil.rmtree(directory)
    return row

def fields(line,prefix):
    require(line.startswith(prefix+' '),'Missing result envelope')
    words=line[len(prefix)+1:].split()
    require(words and all(re.fullmatch(r'[a-z][a-z0-9_]*=[0-9]+',w) for w in words),'Invalid metric')
    row={k:int(v) for k,v in (w.split('=') for w in words)}
    require(len(row)==len(words),'Duplicate metric');return row

def outcome(text,name,seed,m):
    lines=text.splitlines();begins=[s for s in lines if s.startswith('CPU15_CONF_BEGIN ')]
    p=config(m,name)['parameters']
    require(len(begins)==1 and fields(begins[0],'CPU15_CONF_BEGIN')=={
       'seed':seed,'width':p['WIDTH'],'entries':p['PRED_ENTRIES'],'threshold':p['PRED_THRESHOLD']},'Wrong native run identity')
    errors=[s for s in lines if '%Error:' in s or '%Fatal:' in s]
    passes=[s for s in lines if re.search(r'\bCPU15_\w+_PASS\b',s)]
    require(not re.search(r'TIMEOUT|Segmentation fault|AddressSanitizer|runtime error:|%Warning',text),'Unexpected runtime diagnostic')
    if name=='wrap-negative':
        require(not passes and len(errors)==2,'Negative has a pass or unrelated errors')
        checker='cores/cpu15/verification/confidence/cpu15_confidence_tb.sv'
        # Verilator 5.054 uses the basename in Fatal and the declared source
        # path in the following $stop diagnostic. Both must name this checker.
        pattern=r'^\[([0-9]+)\] %Fatal: ('+re.escape(checker)+'|'+re.escape(Path(checker).name)+r'):([0-9]+): Assertion failed in [^:]+: CPU15_CONF_CONFIDENCE(?: .*)?$'
        match=re.fullmatch(pattern,errors[0]);require(match is not None,'Wrong independent negative checker')
        require(errors[1]=='%Error: '+checker+':'+match.group(3)+': Verilog $stop' and
           text.count('CPU15_CONF_CONFIDENCE')==1 and lines.index(begins[0])<lines.index(errors[0]),'Ambiguous negative outcome')
        return {'fatal_id':'CPU15_CONF_CONFIDENCE','tick':int(match.group(1)),'checker_source':checker,'checker_line':int(match.group(3))}
    require(not errors and len(passes)==1 and passes[0].startswith('CPU15_CONF_PASS ') and
       lines.index(begins[0])<lines.index(passes[0]),'Missing clean native completion')
    row=fields(passes[0],'CPU15_CONF_PASS')
    require(set(row)==set('cycles checks records loads stores trains predictions uses replays mismatches replacements saturations domains disabled flushes confidence_mask hits misses ineligible eligible'.split()),'Changed result metrics')
    fixed={'records':326,'loads':52,'stores':52,'trains':48,'replays':1,'mismatches':1,'replacements':2,'domains':2,'disabled':4,'flushes':6,'confidence_mask':15}
    require(all(row[k]==v for k,v in fixed.items()),'Missing confidence product')
    require(row['cycles']>0 and row['checks']>1000 and row['records']>300 and row['predictions']>0 and
       row['uses']>=row['predictions'] and all(row[k]>0 for k in ('saturations','hits','misses','ineligible','eligible')),'Vacuous matrix execution')
    return row

def runs(m):return [(row['name'],seed) for row in m['configurations'] for seed in m['seeds']]+[('wrap-negative',1)]
def execute(m,name,seed,jobs):
    built=build(m,name,jobs);before=inputs(m);label=name+'-'+str(seed)
    command=[str(ROOT/built['binary']),'+SEED='+str(seed)]
    run=native.execute(command,BUILD/'logs'/(label+'.log'),600)
    negative=name=='wrap-negative'
    require(not run['timed_out'] and run['exit_code'] in ((1,-6) if negative else (0,)),'Unexpected native exit: '+run['log'])
    observed=outcome((ROOT/run['log']).read_text(),name,seed,m)
    require(before==inputs(m),'Run inputs changed')
    record={'name':name,'seed':seed,'source_hashes':before,'build_receipt_sha256':sha(BUILD/'builds'/(name+'.json')),
       'binary_sha256':built['binary_sha256'],'execution':run,'observations':observed}
    save(BUILD/'receipts'/(label+'.json'),record);print('CPU15_CONF_RUN_PASS '+label,flush=True)

def collect(m,root=ROOT):
    before=inputs(m);paths=set();built={};observations={}
    first=read(root/rel(BUILD/'builds/e1-t1.json'));workspace=first['workspace'];tool=first['identity']['tool']
    require(PurePosixPath(workspace).is_absolute() and '..' not in PurePosixPath(workspace).parts,'Invalid native workspace')
    prior.validate_tools(tool,workspace)
    for name in [r['name'] for r in m['configurations']]+['wrap-negative']:
        path=rel(BUILD/'builds'/(name+'.json'));row=read(root/path);paths.add(path)
        require(row['name']==name and row['workspace']==workspace and row['jobs'] in (1,2),'Changed build identity')
        sources,mutation,generate,link=commands(m,name,tool,workspace,row['jobs'])
        expected={p:mutation['variant_sha256'] if mutation and p==mutation['variant'] else sha(ROOT/p) for p in sources}
        require(row['identity']=={'sources':expected,'source_order':sources,'tool':tool,'mutation':mutation,
           'configuration':config(m,name)['parameters'],'generate':generate,'link':link},'Changed build inputs')
        binary=row['binary'];require(binary==rel(BUILD/'obj'/name/'cpu15_confidence') and
           (root/binary).read_bytes()[:4]==b'\x7fELF' and sha(root/binary)==row['binary_sha256'],'Changed native binary');paths.add(binary)
        if mutation:require(sha(root/mutation['variant'])==mutation['variant_sha256'],'Changed actual RTL mutant');paths.add(mutation['variant'])
        for key,cmd in (('generate',generate),('link',link)):
            r=row[key];require(r['command']==cmd and r['exit_code']==0 and not r['timed_out'] and
               sha(root/r['log'])==r['log_sha256'],'Changed successful build receipt');paths.add(r['log'])
        built[name]=row
    for name,seed in runs(m):
        label=name+'-'+str(seed);p=rel(BUILD/'receipts'/(label+'.json'));row=read(root/p);paths.add(p)
        require(row['name']==name and row['seed']==seed and row['source_hashes']==before and
           row['build_receipt_sha256']==sha(root/rel(BUILD/'builds'/(name+'.json'))) and row['binary_sha256']==built[name]['binary_sha256'],'Changed native binding')
        r=row['execution'];require(r['command']==[str(Path(workspace)/built[name]['binary']),'+SEED='+str(seed)] and
           not r['timed_out'] and r['exit_code'] in ((1,-6) if name=='wrap-negative' else (0,)) and
           sha(root/r['log'])==r['log_sha256'],'Changed native execution')
        actual=outcome((root/r['log']).read_text(),name,seed,m);require(actual==row['observations'],'Altered semantic result')
        observations[label]=actual;paths.add(r['log'])
    return {'schema_version':1,'cpu':15,'scope':m['scope'],'status':'pass','stage_graduation':'open',
       'verification_closure':'not_claimed','source_hashes':before,'configurations':9,'positive_runs':18,'negative_runs':1,
       'observations':observations,'artifacts':{p:{'sha256':sha(root/p),'bytes':(root/p).stat().st_size} for p in sorted(paths)}}
def publish(m):
    record=collect(m)
    with zipfile.ZipFile(ARCHIVE,'w',zipfile.ZIP_DEFLATED,compresslevel=9) as archive:
        for p in record['artifacts']:archive.write(ROOT/p,p)
    record['archive']={'path':rel(ARCHIVE),'sha256':sha(ARCHIVE),'bytes':ARCHIVE.stat().st_size};save(CERT,record);validate(m)
def validate(m):
    record=read(CERT);require(record['archive']=={'path':rel(ARCHIVE),'sha256':sha(ARCHIVE),'bytes':ARCHIVE.stat().st_size},'Changed archive')
    with tempfile.TemporaryDirectory(prefix='cpu15-confidence-audit-') as directory:
        root=Path(directory)
        with zipfile.ZipFile(ARCHIVE) as z:
            require(len(z.namelist())==len(set(z.namelist())) and set(z.namelist())==set(record['artifacts']) and
               len(z.namelist())<200 and sum(e.file_size for e in z.infolist())<256*1024*1024,'Invalid archive inventory')
            for item in z.infolist():
                p=PurePosixPath(item.filename)
                require(not p.is_absolute() and '..' not in p.parts and not item.is_dir() and not item.flag_bits&1 and
                   ((item.external_attr>>16)&0o170000) in (0,0o100000),'Unsafe archive member')
                data=z.read(item);require(record['artifacts'][item.filename]=={'sha256':hashlib.sha256(data).hexdigest(),'bytes':len(data)},'Altered artifact')
                target=root/item.filename;target.parent.mkdir(parents=True,exist_ok=True);target.write_bytes(data)
        actual=collect(m,root);require(set(record)==set(actual)|{'archive'} and all(record[k]==v for k,v in actual.items()),'Altered certificate claim')
    print('CPU15_CONF_ARCHIVE_PASS configurations=9 positive=18 negative=1 stage_graduation=open',flush=True)
def main():
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('action',choices=('build','test','run','publish','validate'))
    parser.add_argument('--only');parser.add_argument('--jobs',type=int,choices=(1,2),default=1);args=parser.parse_args();m=manifest()
    require(args.only is None or args.only in {r['name'] for r in m['configurations']}|{'wrap-negative'},'Unknown build')
    if args.action=='build':
        for name in ([args.only] if args.only else [r['name'] for r in m['configurations']]+['wrap-negative']):build(m,name,args.jobs)
    if args.action in ('test','run'):
        for name,seed in runs(m):
            if args.only is None or name==args.only:execute(m,name,seed,args.jobs)
    if args.action in ('publish','run'):publish(m)
    if args.action=='validate':validate(m)
if __name__=='__main__':
    try:main()
    except (ValueError,KeyError,OSError,native.Failure,zipfile.BadZipFile) as error:
        print('CPU15_CONF_REJECT '+str(error),file=sys.stderr);sys.exit(1)
