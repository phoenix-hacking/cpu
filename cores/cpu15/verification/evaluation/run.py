#!/usr/bin/env python3
"""Run or independently revalidate CPU15's finite architectural evaluation."""
from __future__ import annotations
import argparse
import concurrent.futures
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time
import zipfile

BASE=Path(__file__).resolve().parent
ROOT=BASE.parents[3]
BUILD=ROOT/'build/cpu15-evaluation'
CERT=BASE/'evidence.json'
ARCHIVE=BASE/'evidence-run.zip'
MANIFEST=BASE/'sources.json'
TEMP=Path('/tmp')/('cpu15-evaluation-'+hashlib.sha256(str(ROOT).encode()).hexdigest()[:16])

def require(condition,message):
    if not condition: raise ValueError(message)

def digest(value): return hashlib.sha256(value).hexdigest()
def sha(path): return digest(path.read_bytes())
def read(path): return json.loads(path.read_text())
def save(path,value):
    path.parent.mkdir(parents=True,exist_ok=True)
    path.write_text(json.dumps(value,indent=2,sort_keys=True)+'\n')

def source_hashes():
    manifest=read(MANIFEST)
    paths=set(manifest['sources'])|{str(MANIFEST.relative_to(ROOT)),str(Path(__file__).relative_to(ROOT))}
    require(len(manifest['sources'])==len(set(manifest['sources'])),'Duplicated compilation unit')
    return {p:sha(ROOT/p) for p in sorted(paths)}

def tool_identity():
    compiler=Path(shutil.which('g++') or 'missing').resolve()
    verilator=ROOT/'.tools/python/verilator/bin/verilator'
    binary=verilator.with_name('verilator_bin')
    require(compiler.is_file() and binary.is_file(),'Pinned compiler is missing; run CPU14 bootstrap')
    version=subprocess.check_output([str(verilator),'--version'],text=True).strip()
    require(version.startswith('Verilator 5.054 '),'Wrong pinned Verilator version')
    return {'verilator':version,'verilator_sha256':sha(binary),'launcher_sha256':sha(verilator),
            'host_compiler':subprocess.check_output([str(compiler),'--version'],text=True).splitlines()[0],
            'host_compiler_path':str(compiler),'host_compiler_sha256':sha(compiler)}

def execute(command,log,timeout=3600):
    start=time.monotonic();log.parent.mkdir(parents=True,exist_ok=True)
    with log.open('w') as stream:
        try:
            result=subprocess.run(command,cwd=ROOT,stdout=stream,stderr=subprocess.STDOUT,timeout=timeout)
            code=result.returncode;timed_out=False
        except subprocess.TimeoutExpired:
            code=124;timed_out=True
    return {'command':command,'exit_code':code,'timed_out':timed_out,
            'duration_seconds':round(time.monotonic()-start,4),'log':str(log.relative_to(BUILD)),
            'sha256':sha(log)}

def compile_commands(name,parameters,sources,tool,jobs):
    directory=TEMP/name/'obj'
    generate=[str(ROOT/'.tools/python/verilator/bin/verilator'),'--cc','--exe','--main',
       '--timing','--assert','--output-split-cfuncs','500','--unroll-count','4',
       '--output-groups','16','--output-groups-size','8388608',
       '-Wall','-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-PINCONNECTEMPTY',
       *['-G'+key+'='+str(value) for key,value in sorted(parameters.items())],
       *sources,'--top-module','cpu15_evaluation_tb','--Mdir',str(directory),'-o','cpu15_evaluation']
    link=['make','-C',str(directory),'-f','Vcpu15_evaluation_tb.mk','-j',str(jobs),
       'CXX='+tool['host_compiler_path'],'LINK='+tool['host_compiler_path'],
       'OPT_FAST=-O1','OPT_SLOW=-O0','CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384']
    return generate,link

def build(name,changes,jobs,tool,hashes,negative=False):
    manifest=read(MANIFEST);parameters={**manifest['baseline_parameters'],**changes}
    sources=list(manifest['sources']);mutation=None
    if negative:
        spec=manifest['mutation'];text=(ROOT/spec['source']).read_text()
        require(text.count(spec['old'])==1,'Mutation must change exactly one actual production expression')
        changed=text.replace(spec['old'],spec['new'])
        mutant=BUILD/name/'variant'/Path(spec['source']).name;mutant.parent.mkdir(parents=True,exist_ok=True)
        mutant.write_text(changed);sources[sources.index(spec['source'])]=str(mutant.relative_to(ROOT))
        mutation={**spec,'mutant':str(mutant.relative_to(BUILD)),'sha256':sha(mutant)}
    generate,link=compile_commands(name,parameters,sources,tool,jobs)
    identity={'source_hashes':hashes,'parameters':parameters,'tools':tool,'generate':generate,'link':link,'mutation':mutation}
    receipt_path=BUILD/name/'build.json';binary=BUILD/name/'native/cpu15_evaluation'
    compiled=TEMP/name/'obj/cpu15_evaluation'
    if receipt_path.is_file() and binary.is_file():
        old=read(receipt_path)
        if old['identity']==identity and old['binary_sha256']==sha(binary) and all(
            old[k]['exit_code']==0 and not old[k]['timed_out'] and sha(BUILD/old[k]['log'])==old[k]['sha256'] for k in ('generate','link')):
            print('CPU15_EVAL_BUILD_CURRENT '+name,flush=True);return old
    print('CPU15_EVAL_BUILD '+name,flush=True)
    if compiled.parent.exists():shutil.rmtree(compiled.parent)
    compiled.parent.mkdir(parents=True)
    first=execute(generate,BUILD/name/'generate.log')
    require(first['exit_code']==0 and not first['timed_out'],'Verilator failed: '+first['log'])
    second=execute(link,BUILD/name/'link.log')
    require(second['exit_code']==0 and not second['timed_out'] and compiled.is_file(),'C++ build failed: '+second['log'])
    require(source_hashes()==hashes,'Compiled source changed while building')
    require(tool_identity()==tool,'Compiler changed during build')
    binary.parent.mkdir(parents=True,exist_ok=True)
    shutil.copy2(compiled,binary)
    receipt={'name':name,'identity':identity,'generate':first,'link':second,'binary':str(binary.relative_to(BUILD)),
             'binary_sha256':sha(binary)}
    save(receipt_path,receipt)
    return receipt

def fields(line,marker):
    require(line.startswith(marker+' '),'Missing marker')
    words=line[len(marker)+1:].split()
    require(all(re.fullmatch(r'[a-z_]+=[0-9]+',word) for word in words),'Malformed integer metrics')
    pairs=[word.split('=') for word in words]
    require(len({k for k,v in pairs})==len(pairs),'Repeated metric')
    return {key:int(value) for key,value in pairs}

def positive(log,trace,parameters,seed):
    lines=log.decode().splitlines()
    require(not any('[Error]' in line or '%Error' in line or '%Fatal' in line or '$fatal' in line for line in lines),'Healthy execution contains an error')
    begins=[line for line in lines if line.startswith('CPU15_EVAL_BEGIN ')]
    passes=[line for line in lines if line.startswith('CPU15_EVAL_PASS ')]
    require(len(begins)==len(passes)==1,'Missing or repeated execution envelope')
    begin=fields(begins[0],'CPU15_EVAL_BEGIN')
    require(begin=={'seed':seed,'width':parameters['WIDTH'],'table':parameters['VP_ENTRIES'],
       'confidence':parameters['VP_THRESHOLD'],'entry_age':parameters['RA_THRESHOLD'],
       'exploration_slots':parameters['EXPLORATION_SLOTS'],'pseudo_budget':parameters['PSEUDO_BUDGET']},'Wrong compiled parameter identity')
    rows=[fields(line,'CPU15_EVAL_CASE') for line in lines if line.startswith('CPU15_EVAL_CASE ')]
    require(len(rows)==16 and {(r['workload'],r['variant']) for r in rows}=={(w,v) for w in range(4) for v in range(4)},'Missing workload/ablation cell')
    expected_fields={'workload','variant','cycles','records','comparisons','loads','stores','physical_reads','physical_writes',
       'entries','restores','pseudo','issued','executed','fetches','prefetches','accepted_fills','rejected_fills','useful_fills',
       'late_fills','useless_fills','fill_evictions','pollution_misses','predictions','matched_values','mismatches','replays',
       'early_captures','lead_cycles','correct_lead_cycles','data_response_latency','data_returns',
       'maximum_data_response_latency','physical_latency','interface_toggles','cache_hits','cache_misses',
       'load_residence_cycles','max_load_residence','root_load_residence','root_loads'}
    traces={cell:[] for cell in {(w,v) for w in range(4) for v in range(4)}}
    for line in trace.decode().splitlines():
        match=re.fullmatch(r'([0-3]) ([0-3]) ([0-9]+) ([0-9a-f]+)',line)
        require(match is not None,'Malformed architectural trace')
        w,v,index=map(int,match.groups()[:3]);values=traces[(w,v)]
        require(index==len(values),'Noncontiguous architectural trace index');values.append(match[4])
    for row in rows:
        require(set(row)==expected_fields,'Missing or added measurement')
        w,v=row['workload'],row['variant']
        require(row['records']==len(traces[(w,v)])>0 and row['cycles']>0,'Missing retirements or cycles')
        require(traces[(w,v)]==traces[(w,0)],'Archived architectural trace differs between ablations')
        require(row['comparisons']==(row['records'] if v else 0),'Wrong complete trace-comparison count')
        require(row['entries']==row['restores'],'Undrained runahead epoch')
        require(row['useful_fills']+row['late_fills']+row['useless_fills']==row['accepted_fills'],'Incomplete accepted-fill classification')
        require(row['predictions']==row['matched_values']+row['mismatches'],'Incomplete prediction validation')
        if not v&1:require(row['predictions']==0,'Disabled prediction executed')
        if not v&2:require(row['entries']==row['pseudo']==row['prefetches']==0,'Disabled runahead executed')
        require(row['root_loads']==(0 if w==3 else 6),'Original six-call root-load inventory changed')
        if w==3:require(row['predictions']==row['entries']==row['loads']==0,'Compute control performed data speculation')
    summary=fields(passes[0],'CPU15_EVAL_PASS')
    require(summary['cases']==16 and summary['records']==sum(r['records'] for r in rows) and
       summary['comparisons']==sum(r['comparisons'] for r in rows) and summary['checks']>summary['records'],
       'Execution totals disagree with independent per-case products')
    # A campaign with no active mechanisms would still have matching traces;
    # require observed admission/exploration on the actual synthetic workloads.
    require(sum(r['predictions'] for r in rows)>0 and sum(r['mismatches'] for r in rows)>0,'No real prediction and mismatch exercised')
    require(sum(r['entries'] for r in rows)>0 and sum(r['prefetches'] for r in rows)>0,'No real runahead memory work exercised')
    return {'cases':rows,'summary':summary,'trace_sha256':digest(trace)}

def negative(log,checker):
    lines=log.decode().splitlines()
    require(not any(line.startswith('CPU15_EVAL_PASS ') for line in lines),'Mutant claimed pass')
    fatal=[line for line in lines if '%Fatal:' in line]
    require(len(fatal)==1 and checker in fatal[0],'Mutant failed at an unexpected checker')
    return {'checker':checker,'fatal':fatal[0]}

def execute_build(receipt,seed,negative_run=False):
    name=receipt['name'];directory=BUILD/name/('seed-'+str(seed));directory.mkdir(parents=True,exist_ok=True)
    trace=directory/'traces.txt';log=directory/'run.log'
    command=[str(BUILD/receipt['binary']),'+SEED='+str(seed),'+TRACE_FILE='+str(trace)]
    outcome=execute(command,log,1800)
    require(not outcome['timed_out'],'Native execution timed out')
    if negative_run:
        require(outcome['exit_code']!=0,'Missing-validation mutant unexpectedly passed')
        product=negative(log.read_bytes(),read(MANIFEST)['mutation']['checker'])
    else:
        require(outcome['exit_code']==0,'Native program failed: '+str(log))
        product=positive(log.read_bytes(),trace.read_bytes(),receipt['identity']['parameters'],seed)
    return {'build':name,'seed':seed,'negative':negative_run,'execution':outcome,
            'trace':str(trace.relative_to(BUILD)),'trace_sha256':sha(trace),'product':product}

def write_report(record):
    rows=[]
    for run in record['runs']:
        if not run['negative']:
            for case in run['product']['cases']:rows.append({'configuration':run['build'],'seed':run['seed'],**case})
    save(BASE/'measurements.json',{'schema_version':1,'scope':'finite_cpu15_synthetic_workloads','rows':rows})
    manifest=read(MANIFEST)
    text=['# CPU15 measured evaluation','','The accepted certificate records actual native execution of the policy core. These are synthetic instruction programs with a deliberately bounded 600-cycle root-read service delay. The measurements are not application speedup claims.','',
        'All four mechanism variants execute identical instruction and memory images. Every retirement is checked by the independent SystemVerilog architectural model, and complete retirement traces are compared and archived.','',
        '## Baseline parameter point, seed 1','',
        '| Workload | Mechanisms | Cycles | Relative cycles | Predictions correct/wrong | Pseudo instructions | Useful/late/useless fills | Replacement pollution proxy |',
        '|---|---|---:|---:|---:|---:|---:|---:|']
    selected=[row for row in rows if row['configuration']=='baseline' and row['seed']==1]
    baseline={row['workload']:row['cycles'] for row in selected if row['variant']==0}
    for row in selected:
        text.append('| '+manifest['workloads'][row['workload']]+' | '+manifest['variants'][row['variant']]+' | '+
           str(row['cycles'])+' | '+f"{row['cycles']/baseline[row['workload']]:.3f}"+' | '+
           f"{row['matched_values']}/{row['mismatches']} | {row['pseudo']} | {row['useful_fills']}/{row['late_fills']}/{row['useless_fills']} | {row['pollution_misses']} |")
    text+=['','## One-factor parameter sweeps','',
       'Each point changes exactly the named parameter from the baseline. All points execute all four workloads, all four mechanism variants and both seeds. Raw per-case counts, complete traces, build commands, tool hashes and the exact negative result are retained.','',
       '| Configuration | Changed actual RTL parameter |','|---|---|']
    for name,changes in manifest['configurations'].items():
        text.append('| '+name+' | '+(', '.join(k+'='+str(v) for k,v in changes.items()) or 'Defaults in sources.json')+' |')
    text+=['','## Measurement boundaries','',
       '- Prediction lead is the number of cycles from the first actual operand capture using an accepted prediction to its genuine actual-value validation. Correct lead excludes mismatches. Early capture is observable work; it is not guaranteed critical-path benefit.',
       '- Useful fills are accepted exploratory fills later observed as the resident cache source of an accepted normal demand hit. Each fill is counted at most once. Remaining fills are late if an ordinary physical read to the same word was already outstanding at acceptance, otherwise useless within the measured program window. A previously demanded word alone does not make a fill late.',
       '- Fill eviction counts valid different-address victims displaced by accepted prefetch fills. Pollution is a replacement-only proxy: actual demand misses whose address remains in a demand-only direct-mapped shadow cache over the same accepted demand stream. The shadow cache uses immediate replacement and does not model miss timing or a separate core execution.',
       '- Data response latency includes physical normal and exploratory data reads. Retired-load residence measures allocation of the surviving dynamic load through retirement, and excludes time spent in canceled attempts. These are explicitly not unrestricted end-to-end architectural load latency. Cycles cover reset release through the terminal architectural breakpoint; all variants use the same bounded provider rule.',
       '- Interface toggles count Hamming changes in observed external request/response payloads and their four valid/ready controls at clock boundaries. They exclude internal capacitance, clocks, physical implementation and idle-cycle gating. They are an activity proxy, not power in watts.',
       '- Issued/completed normal execution and runahead pseudo instructions are measured separately. No result is presented as a formal proof, unrestricted ISA certification, software boot result or physical-design signoff.',
       '', 'The full CPU15 graduation register remains normative. Passing this finite evaluation does not replace remaining recovery, ownership, inherited-software or physical implementation obligations.','']
    (BASE/'RESULTS.md').write_text('\n'.join(text))

def run(args):
    manifest=read(MANIFEST);hashes=source_hashes();tool=tool_identity()
    names=list(manifest['configurations']) if not args.config else [args.config]
    builds=[];runs=[]
    def one_point(name):
        require(name in manifest['configurations'],'Unknown parameter configuration')
        receipt=build(name,manifest['configurations'][name],args.jobs,tool,hashes)
        point_runs=[]
        for seed in manifest['seeds']:
            print('CPU15_EVAL_RUN '+name+' '+str(seed),flush=True)
            outcome=execute_build(receipt,seed);point_runs.append(outcome)
            save(BUILD/name/('seed-'+str(seed))/'receipt.json',outcome)
        # Generated compiler intermediates are reproducible; retain executable,
        # logs and source-bound receipt while making room for the next point.
        if args.prune:
            shutil.rmtree(TEMP/name,ignore_errors=True)
        return receipt,point_runs
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.parallel) as pool:
        futures={name:pool.submit(one_point,name) for name in names}
        for name in names:
            receipt,point_runs=futures[name].result();builds.append(receipt);runs.extend(point_runs)
    if args.config:
        print('CPU15_EVAL_PARTIAL_PASS '+args.config,flush=True);return
    receipt=build('missing-value-validation',{},args.jobs,tool,hashes,True);builds.append(receipt)
    runs.append(execute_build(receipt,1,True))
    require(source_hashes()==hashes,'Sources changed during campaign')
    record={'schema_version':1,'cpu':15,'status':'pass','scope':'finite_architectural_evaluation','workspace':str(ROOT),
            'stage_graduation':'open','source_hashes':hashes,'tools':tool,'builds':builds,'runs':runs}
    members={}
    for row in builds:
        for key in ('generate','link'):members[row[key]['log']]=(BUILD/row[key]['log']).read_bytes()
        members[row['binary']]=(BUILD/row['binary']).read_bytes()
        if row['identity']['mutation']:
            p=row['identity']['mutation']['mutant'];members[p]=(BUILD/p).read_bytes()
    for row in runs:
        p=row['execution']['log'];members[p]=(BUILD/p).read_bytes()
        p=row['trace'];members[p]=(BUILD/p).read_bytes()
    record['member_sha256']={p:digest(data) for p,data in sorted(members.items())}
    write_report(record)
    record['published_outputs']={name:sha(BASE/name) for name in ('measurements.json','RESULTS.md')}
    save(CERT,record)
    with zipfile.ZipFile(ARCHIVE,'w',zipfile.ZIP_DEFLATED,compresslevel=9) as target:
        target.writestr('evidence.json',CERT.read_bytes())
        for p,data in members.items():target.writestr(p,data)
    if args.prune:shutil.rmtree(TEMP/'missing-value-validation',ignore_errors=True)
    validate()

def validate():
    manifest=read(MANIFEST);record=read(CERT)
    require(record['status']=='pass' and record['stage_graduation']=='open','Overstated or missing result')
    require(record['source_hashes']==source_hashes(),'Current source differs from executed source')
    require(set(record['published_outputs'])=={'measurements.json','RESULTS.md'} and
       all(sha(BASE/name)==expected for name,expected in record['published_outputs'].items()),'Published measurements/report changed')
    def commands_equal(recorded,current):
        prior_temp='/tmp/cpu15-evaluation-'+hashlib.sha256(record['workspace'].encode()).hexdigest()[:16]
        return [s.replace(record['workspace'],'<WORKSPACE>').replace(prior_temp,'<BUILD_TEMP>') for s in recorded]==[s.replace(str(ROOT),'<WORKSPACE>').replace(str(TEMP),'<BUILD_TEMP>') for s in current]
    expected=set(manifest['configurations'])|{'missing-value-validation'}
    require({b['name'] for b in record['builds']}==expected and len(record['builds'])==len(expected),'Incomplete build inventory')
    runs={(name,seed,False) for name in manifest['configurations'] for seed in manifest['seeds']}|{('missing-value-validation',1,True)}
    require({(r['build'],r['seed'],r['negative']) for r in record['runs']}==runs and len(record['runs'])==len(runs),'Incomplete execution product')
    with zipfile.ZipFile(ARCHIVE) as archive:
        require(len(archive.namelist())==len(set(archive.namelist())),'Duplicate archive paths')
        require(set(archive.namelist())==set(record['member_sha256'])|{'evidence.json'},'Archive membership changed')
        require(archive.read('evidence.json')==CERT.read_bytes(),'Certificate/archive mismatch')
        for path,expected_hash in record['member_sha256'].items():require(digest(archive.read(path))==expected_hash,'Archived payload changed: '+path)
        build_by_name={b['name']:b for b in record['builds']}
        for row in record['builds']:
            identity=row['identity'];name=row['name']
            require(identity['source_hashes']==record['source_hashes'] and identity['tools']==record['tools'],'Build input identity changed')
            parameters={**manifest['baseline_parameters'],**manifest['configurations'].get(name,{})}
            require(identity['parameters']==parameters,'Compiled parameter assignment changed')
            sources=manifest['sources'].copy()
            if name=='missing-value-validation':
                spec=manifest['mutation'];mut=identity['mutation']
                require({key:mut[key] for key in spec}==spec,'Negative changed its production fault')
                changed=(ROOT/spec['source']).read_text().replace(spec['old'],spec['new']).encode()
                require(archive.read(mut['mutant'])==changed,'Mutant is not the declared production edit')
                sources[sources.index(spec['source'])]=str((BUILD/mut['mutant']).relative_to(ROOT))
            else:require(identity['mutation'] is None,'Healthy build mutated production RTL')
            generate,link=compile_commands(name,parameters,sources,record['tools'],int(identity['link'][6]))
            require(commands_equal(identity['generate'],generate) and commands_equal(identity['link'],link),'Recorded compilation command changed')
            for key in ('generate','link'):
                require(row[key]['exit_code']==0 and not row[key]['timed_out'] and row[key]['command']==identity[key], 'Build failed or changed command')
                require(digest(archive.read(row[key]['log']))==row[key]['sha256'],'Build log changed')
            require(digest(archive.read(row['binary']))==row['binary_sha256'],'Executed binary changed')
        for row in record['runs']:
            execution=row['execution'];require(not execution['timed_out'],'Timed-out execution')
            build_row=build_by_name[row['build']]
            require(commands_equal(execution['command'],[str(BUILD/build_row['binary']),'+SEED='+str(row['seed']),'+TRACE_FILE='+str(BUILD/row['trace'])]),'Native command changed')
            log=archive.read(execution['log']);trace=archive.read(row['trace'])
            require(digest(log)==execution['sha256'] and digest(trace)==row['trace_sha256'],'Execution bytes changed')
            if row['negative']:
                require(execution['exit_code']!=0,'Mutant passed')
                product=negative(log,manifest['mutation']['checker'])
            else:
                require(execution['exit_code']==0,'Healthy native run failed')
                product=positive(log,trace,build_row['identity']['parameters'],row['seed'])
            require(product==row['product'],'Recomputed trace/measurements differ')
    print('CPU15_EVAL_VALIDATE_PASS configurations='+str(len(manifest['configurations']))+' native_runs='+str(len(record['runs'])),flush=True)

def main():
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('action',choices=['run','validate'])
    parser.add_argument('--jobs',type=int,default=1);parser.add_argument('--parallel',type=int,default=1)
    parser.add_argument('--config');parser.add_argument('--prune',action='store_true')
    args=parser.parse_args()
    require(1<=args.jobs<=8 and 1<=args.parallel<=4,'Invalid concurrency')
    if args.action=='run':run(args)
    else:validate()

if __name__=='__main__':
    try:main()
    except (ValueError,OSError,KeyError,subprocess.CalledProcessError) as exc:
        print('CPU15_EVAL_REJECT '+str(exc),file=sys.stderr);sys.exit(1)
