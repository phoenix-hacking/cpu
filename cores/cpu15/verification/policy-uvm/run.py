#!/usr/bin/env python3
"""Execute actual policy-core UVM/inherited programs and retain source-bound evidence."""
from __future__ import annotations
import argparse
import gzip
import hashlib
import importlib.util
import json
from pathlib import Path, PurePosixPath
import re
import shutil
import sys
import tempfile
import zipfile

BASE=Path(__file__).resolve().parent
ROOT=BASE.parents[3]
BUILD=ROOT/'build/cpu15-policy-uvm'
CERT=BASE/'evidence.json'
ARCHIVE=BASE/'evidence-run.zip'

def module(name,path):
    s=importlib.util.spec_from_file_location(name,path);v=importlib.util.module_from_spec(s);sys.modules[name]=v;s.loader.exec_module(v);return v
prior=module('cpu15_policy_uvm_prior',BASE.parent/'run-wave1.py')
native=module('cpu15_policy_uvm_native',ROOT/'tools/cpu14-wave3.py')
prepared=module('cpu15_policy_uvm_prepared',BASE/'prepare.py')
sha,read,save,require=prior.sha,prior.read,prior.save,prior.require
rel=prior.rel

def compile_configuration(config):
    return {key:config[key] for key in ("top","width","uvm","sources")}
LOADED={Path(__file__):sha(Path(__file__)),Path(prior.__file__):sha(Path(prior.__file__)),
  Path(native.__file__):sha(Path(native.__file__)),Path(prepared.__file__):sha(Path(prepared.__file__)),
  prior.COVERAGE_HELPER:sha(prior.COVERAGE_HELPER)}

def manifest():
    m=read(BASE/'sources.json');require(m==prepared.manifest(),'Changed generated campaign inventory')
    for name,text in prepared.expected().items():require((BASE/name).read_text()==text,'Changed inherited checker adapter: '+name)
    return m

def hashes(m):
    require(all(sha(path)==digest for path,digest in LOADED.items()),'An executing runner/helper changed in memory')
    names=set()
    for config in m['builds'].values():names.update(config['sources'])
    names.update(rel(p) for p in BASE.glob('*') if p.is_file() and p.suffix in ('.py','.sv','.md','.json') and p.name not in ('evidence.json',))
    names.update((rel(Path(prior.__file__)),rel(Path(native.__file__)),rel(prior.COVERAGE_HELPER),
      'cores/cpu15/verification/wave1-toolchain.json','third_party/accellera/uvm-2020.3.2.tar.gz',
      'cores/cpu15/verification/policy-completion/control-config.json','cores/cpu15/verification/wave3/sources.json'))
    names.update(read(BASE/'origins.json'))
    pending=list(names)
    while pending:
        name=pending.pop()
        if not name.endswith(('.sv','.svh')):continue
        for included in re.findall(r'`include\s+"([^"]+)"',(ROOT/name).read_text()):
            if included=='uvm_macros.svh':continue
            path=next((p for p in ((ROOT/name).parent/included,ROOT/included) if p.is_file()),None)
            require(path is not None,'Missing transitive include: '+included)
            key=rel(path)
            if key not in names:names.add(key);pending.append(key)
    return {name:sha(ROOT/name) for name in sorted(names)}

def sources(config,name,materialize=False):
    values=config['sources'].copy();mutation=config.get('mutation')
    if mutation:
        original=(ROOT/mutation['source']).read_text()
        require(original.count(mutation['old'])==1,'Production mutation must replace one real expression')
        changed=original.replace(mutation['old'],mutation['new'])
        require(changed!=original,'Production mutation is a no-op')
        path=BUILD/'variants'/name/Path(mutation['source']).name
        if materialize:path.parent.mkdir(parents=True,exist_ok=True);path.write_text(changed)
        values[values.index(mutation['source'])]=rel(path)
        return values,{**mutation,'original_sha256':sha(ROOT/mutation['source']),
          'variant':rel(path),'variant_sha256':hashlib.sha256(changed.encode()).hexdigest()}
    return values,None

def commands(config,name,tool,workspace,jobs):
    root=Path(workspace);directory=intermediate(workspace,name)
    values,_=sources(config,name)
    generate=[str(root/'.tools/python/verilator/bin/verilator'),'--cc','--exe','--main','--timing','--assert',
      '--coverage-user','--output-split-cfuncs','500','--unroll-count','4','--output-groups','32',
      '--output-groups-size','8388608']
    if config['uvm']:
        generate+=['-Wno-fatal','-Wno-lint','-Wno-style','-Wno-TIMESCALEMOD','+define+UVM_NO_DPI',
          '+incdir+'+str(root/'.tools/uvm/src'),str(root/'.tools/uvm/src/uvm_pkg.sv')]
    else:generate+=['-Wall','-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-PINCONNECTEMPTY']
    generate+=['-GWIDTH='+str(config['width']),*values,'--top-module',config['top'],'--Mdir',str(directory),'-o','simulator']
    link=['make','-C',str(directory),'-f','V'+config['top']+'.mk','-j',str(jobs),
      'CXX='+tool['host_compiler_path'],'LINK='+tool['host_compiler_path'],'OPT_FAST=-O0','OPT_SLOW=-O0',
      'CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384']
    return generate,link

def intermediate(workspace,name):
    # Workspace ownership is part of the exact recipe, avoiding shared native
    # directories across simultaneous conversations or independent checkouts.
    identity=hashlib.sha256(workspace.encode()).hexdigest()[:16]
    return Path('/tmp')/('cpu15-policy-uvm-'+identity+'-'+name)

def build(m,name,jobs):
    config=m['builds'][name];tool=prior.tools();values,mutation=sources(config,name,True)
    generate,link=commands(config,name,tool,str(ROOT),jobs)
    source_hashes={p:sha(ROOT/p) for p in values}
    # A build captures compiled sources and direct/transitive SV includes. Runner
    # and contract hashes are captured independently at each actual execution.
    all_hashes=hashes(m)
    source_hashes.update({p:d for p,d in all_hashes.items() if p.endswith('.svh')})
    identity={'configuration':compile_configuration(config),'source_hashes':source_hashes,'source_order':values,
      'tool':tool,'mutation':mutation,'generate':generate,'link':link}
    path=BUILD/'builds'/(name+'.json');binary=BUILD/'obj'/name/'simulator'
    if path.is_file() and binary.is_file():
        row=read(path)
        if row.get('identity')==identity and row['binary_sha256']==sha(binary) and all(
          row[k]['exit_code']==0 and not row[k]['timed_out'] and sha(ROOT/row[k]['log'])==row[k]['log_sha256'] for k in ('generate','link')):
            print('CPU15_POLICY_UVM_BUILD_CURRENT '+name,flush=True);return row
    binary.parent.mkdir(parents=True,exist_ok=True)
    directory=intermediate(str(ROOT),name)
    if directory.exists():shutil.rmtree(directory)
    directory.mkdir(parents=True)
    print('CPU15_POLICY_UVM_BUILD '+name,flush=True)
    generated=native.execute(generate,BUILD/'build-logs'/(name+'-generate.log'),1200)
    require(generated['exit_code']==0 and not generated['timed_out'],'Verilator generation failed: '+name)
    linked=native.execute(link,BUILD/'build-logs'/(name+'-link.log'),5400)
    require(linked['exit_code']==0 and not linked['timed_out'] and (directory/'simulator').is_file(),'Host build failed: '+name)
    shutil.copy2(directory/'simulator',binary)
    require(source_hashes=={p:sha(ROOT/p) for p in source_hashes},'Compiled inputs changed during build')
    require(tool==prior.tools(),'Compiler/runtime changed during build')
    require(binary.read_bytes()[:4]==b'\x7fELF','Native binary is not an ELF executable')
    row={'name':name,'workspace':str(ROOT),'jobs':jobs,'identity':identity,'binary':rel(binary),
      'binary_sha256':sha(binary),'generate':generated,'link':linked}
    save(path,row);shutil.rmtree(directory);return row

def fields(text):
    tokens=text.strip().split()
    if tokens and re.fullmatch(r'CPU(?:14|15)_[A-Z0-9_]+',tokens[0]):tokens=tokens[1:]
    require(tokens and all(re.fullmatch(r'[a-z][a-z0-9_]*=[0-9]+',token) for token in tokens),'Malformed result envelope')
    values=[token.split('=') for token in tokens]
    require(len(values)==len({k for k,_ in values}),'Duplicate result field')
    return {k:int(v) for k,v in values}

def outcome(text,row,config):
    lines=text.splitlines();width=config['width'];seed=row['seed'];group=row['group']
    marker={'uvm':'CPU15_POLICY_UVM_BEGIN','inherited':'CPU15_POLICY_INHERITED_BEGIN',
      'reset':'CPU15_POLICY_INHERITED_BEGIN','consumers':'CPU15_POLICY_CONSUMERS_BEGIN',
      'probes':'CPU15_POLICY_PROBES_BEGIN','policy-fault':'CPU15_POLICY_BEGIN'}[group]
    begins=[l for l in lines if l.startswith(marker+' ')]
    require(len(begins)==1 and fields(begins[0])=={'width':width,'seed':seed},'Wrong or duplicate run identity')
    begin_position=lines.index(begins[0])
    def messages(severity):
        prefix='UVM_'+severity
        return [line for line in lines if line.startswith(prefix+' ') and
          not re.fullmatch(prefix+r'\s*:\s*[0-9]+',line)]
    def cases_between(prefix,completion,expected_keys):
        ending=lines.index(completion)
        require(begin_position<ending,'Completion preceded execution identity')
        records=[(position,fields(line)) for position,line in enumerate(lines) if line.startswith(prefix+' ')]
        require(all(begin_position<position<ending and set(record)==set(expected_keys)
          for position,record in records),'Malformed or out-of-envelope case record')
        return [record for _,record in records]
    require(not re.search(r'Segmentation fault|TIMEOUT|AddressSanitizer|runtime error:',text),'Runtime failure diagnostic')
    fatal=row.get('fatal_id')
    if fatal:
        require('CPU15_POLICY_UVM_PASS' not in text,'Negative printed a positive result')
        if row['fault_kind']=='copied_retirement_observation':
            require(text.count('CPU15_UVM_MONITOR_MUTATION pc=')==1,'No unique monitor fault injection')
            hits=[l for l in messages('FATAL') if '['+fatal+']' in l]
            require(len(hits)==1 and 'cpu15_policy_uvm_pkg.sv(' in hits[0],'Wrong UVM scoreboard checker')
            require(not messages('ERROR') and len(messages('FATAL'))==1,'Unrelated UVM failure')
            summary=re.findall(r'^UVM_(ERROR|FATAL)\s*:\s*([0-9]+)$',text,re.M)
            require(len(summary)==2 and dict(summary)=={'ERROR':'0','FATAL':'1'},'Wrong UVM negative report summary')
            require('%Error:' not in text and '%Fatal:' not in text,'Unrelated native failure in UVM negative')
        else:
            filename=Path(config['checker_source']).name
            pattern=r'%Fatal: '+re.escape(filename)+r':([0-9]+): Assertion failed in .*: '+re.escape(fatal)+r'\b'
            hits=[line for line in lines if re.search(pattern,line)]
            require(len(hits)==1 and text.count(fatal)==1,'Wrong exact production-fault checker')
            require(sum('%Fatal:' in l for l in lines)==1,'Unrelated native fatal')
            line_number=re.search(pattern,hits[0]).group(1)
            errors=[line for line in lines if '%Error:' in line]
            require(errors==['%Error: '+config['checker_source']+':'+line_number+': Verilog $stop'],
              'Unexpected secondary native error')
            require(not messages('ERROR') and not messages('FATAL'),'Unrelated UVM diagnostic in native negative')
        require(begin_position<lines.index(hits[0]),'Failure preceded actual execution')
        return {'fatal_id':fatal,'fault_kind':row['fault_kind']}
    require(not re.search(r'%Error:|%Fatal:|Assertion failed',text) and not messages('ERROR') and not messages('FATAL'),
      'Positive simulator failure')
    if group=='uvm':
        passes=[l for l in lines if l.startswith('UVM_INFO ') and '[CPU15_POLICY_UVM_PASS]' in l]
        require(len(passes)==1,'Missing or duplicate UVM completion')
        actual=fields(passes[0].split('[CPU15_POLICY_UVM_PASS]',1)[1])
        require(set(actual)=={'cases','records','stores','checks','writes','predictions','uses','cycles'},'Malformed UVM result')
        require(actual['cases']==10 and actual['records']==382 and actual['predictions']==8 and actual['uses']>=8
          and min(actual[k] for k in ('stores','checks','writes','cycles'))>0,'Vacuous UVM campaign')
        cases=cases_between('CPU15_UVM_CASE',passes[0],('profile','width','total_records','total_checks'))
        require(len(cases)==10 and [c['profile'] for c in cases]==list(range(10)),'Missing UVM sequenced case')
        require(all(c['width']==width for c in cases),'Wrong UVM case width')
        require(cases[-1]['total_records']==actual['records'],'UVM record totals disagree')
        contract=config['fixture_cases']
        fixture_cases=cases_between(contract['marker'],passes[0],contract['fields'])
        require(len(fixture_cases)==len(contract['rows']),'Missing original policy program completion')
        cumulative=0;previous_checks=0
        for expected,fixture,observed in zip(contract['rows'],fixture_cases,cases):
            require(all(fixture[key]==value for key,value in expected.items()),'Changed original policy program inventory')
            require(all(fixture[key]>=value for key,value in contract['minimum'].items()),'Vacuous original program checker')
            cumulative+=fixture['records']
            require(observed['total_records']==cumulative and observed['total_checks']>previous_checks,
              'UVM observations disagree with completed architectural programs')
            previous_checks=observed['total_checks']
        for key,target in (('records','records'),('cycles','cycles'),('predictions','predictions'),('uses','uses'),('writes','writes'),('stores','stores')):
            require(sum(fixture[key] for fixture in fixture_cases)==actual[target],'UVM/fixture totals disagree: '+key)
        require(actual['checks']==cases[-1]['total_checks']+11,'Missing UVM final inventory checks')
        summary=re.findall(r'^UVM_(ERROR|FATAL)\s*:\s*([0-9]+)$',text,re.M)
        require(len(summary)==2 and dict(summary)=={'ERROR':'0','FATAL':'0'},'Missing clean UVM report summary')
        warnings=messages('WARNING')
        require(len(warnings)<=2 and all('[NO_DPI_USED]' in l or '[NO_VISIT_CHECK]' in l for l in warnings),'Unexpected UVM warning')
    elif group in ('consumers','probes'):
        pm='CPU15_POLICY_'+group.upper()+'_PASS'
        passes=[l for l in lines if l.startswith(pm+' ')]
        require(len(passes)==1,'Missing or duplicate prediction completion')
        actual=fields(passes[0])
        if group=='probes':
            require(set(actual)==set(config['metrics']),'Unexpected inherited prediction result fields')
            for key,value in config['exact'].items():require(actual[key]==value,'Changed inherited prediction gate: '+key)
            for key,value in config['minimum'].items():require(actual[key]>=value,'Vacuous inherited prediction gate: '+key)
            cases=cases_between('CPU15_W2_CASE',passes[0],('case','records','checks','predictions','uses','replays','coherent_stores'))
            require(len(cases)==10 and [c['case'] for c in cases]==list(range(10)),'Missing inherited prediction case')
            for source,target in (('records','architectural_records'),('predictions','predictions'),('uses','predicted_captures'),('replays','replays'),('coherent_stores','coherent_stores')):
                require(sum(c[source] for c in cases)==actual[target],'Prediction case totals disagree: '+source)
        else:
            require(set(actual)=={'cases','cells','checks','cycles','records','comparisons','predictions','trains','reads','writes','coherent_stores'},'Unexpected consumer result fields')
            require(actual['cases']==24 and actual['cells']==16 and actual['predictions']==16 and
              actual['writes']==actual['coherent_stores']==120 and actual['records']==699 and actual['comparisons']==466,
              'Changed actual consumer/trace/store inventory')
            cases=cases_between('CPU15_PC_CASE',passes[0],('case','kind','changed','before','enabled','cycles','checks','records','routes','captures','consumers','replays','validation_cycle','route_cycle','capture_cycle','consumer_cycle','replay_cycle','canceled'))
            require(len(cases)==24 and [c['case'] for c in cases]==list(range(24)),'Missing consumer case')
            expected=[(k,c,0,0) for k in range(4) for c in range(2)]+[(k,c,t,1) for k in range(4) for c in range(2) for t in range(2)]
            require([(c['kind'],c['changed'],c['before'],c['enabled']) for c in cases]==expected,'Changed consumer program order')
            for key in ('checks','cycles','records'):require(sum(c[key] for c in cases)==actual[key],'Consumer case totals disagree: '+key)
            enabled=[c for c in cases if c['enabled']==1]
            require({(c['kind'],c['changed'],c['before']) for c in enabled}==
              {(k,v,t) for k in range(4) for v in range(2) for t in range(2)},'Missing consumer/value/timing product')
            for c in enabled:
                require(c['routes']>0 and c['replays']==c['changed'],'Missing real operand route or replay')
                if c['changed'] and c['before']:require(c['captures']==0 and c['consumers']==0 and c['canceled']==1,'Failed validation-first mismatch leaked a consumer')
                elif c['before']:require(0<c['validation_cycle']<c['capture_cycle']<c['consumer_cycle'],'Missing validation-first actual timing')
                else:require(0<c['route_cycle']<c['capture_cycle']<c['consumer_cycle']<c['validation_cycle'],'Missing consumer-first actual timing')
    else:
        pm='CPU15_POLICY_RESET_INHERITED_PASS' if group=='reset' else 'CPU15_POLICY_INHERITED_PASS'
        passes=[l for l in lines if l.startswith(pm+' ')]
        require(len(passes)==1,'Missing or duplicate inherited completion')
        actual=fields(passes[0]);require(actual['width']==width and actual['seed']==seed,'Wrong inherited result identity')
        require(begin_position<lines.index(passes[0]),'Completion preceded actual execution')
        if group=='reset':
            require(set(actual)=={'width','seed','cases','warm','pause','reset_edges','stale','occupied','events','stores','fabric_checks','irq_blocked'},'Unexpected reset result fields')
            require(actual['cases']==38 and actual['warm']==19 and actual['pause']==19 and
              actual['reset_edges']>=38 and actual['stale']>=38 and actual['irq_blocked']>=6 and
              min(actual[k] for k in ('occupied','events','stores','fabric_checks'))>0,'Incomplete inherited reset product')
            matches=[(i,re.fullmatch(r'CPU14_MATRIX id=CPU14-V014 group=core_reset cell=mode([0-2])-target([0-6])-reset([01]) checks=([0-9]+)',line)) for i,line in enumerate(lines) if line.startswith('CPU14_MATRIX ')]
            require(len(matches)==38 and all(match and begin_position<i<lines.index(passes[0]) for i,match in matches),'Malformed or incomplete reset case envelope')
            require({tuple(int(v) for v in match.groups()[:3]) for _,match in matches}==
              {(m,t,r) for m in range(3) for t in range(7) for r in range(2) if t!=1 or m==2},'Missing inherited reset state product')
            require(all(int(match.group(4))>0 for _,match in matches),'Vacuous inherited reset checker')
            observations=cases_between('CPU15_POLICY_RESET_CASE',passes[0],('width','seed','mode','target','warm','count','stale','reset_edges'))
            expected=[(m,t,r) for m in range(3) for t in range(7) for r in range(2) if t!=1 or m==2]
            require(len(observations)==38 and [(c['mode'],c['target'],c['warm']) for c in observations]==expected,
              'Missing or reordered native reset observation')
            require(all(c['width']==width and c['seed']==seed and c['count']==index+1 and
              c['stale']>=index+1 for index,c in enumerate(observations)),
              'Wrong reset identity or cumulative observations')
            previous_stale=0;previous_edges=0
            for observation in observations:
                require(observation['stale']>previous_stale,'Reset case omitted the real stale-response challenge')
                if observation['warm']:
                    require(observation['reset_edges']>=previous_edges+2,'Warm reset omitted its qualified reset edges')
                else:
                    require(observation['reset_edges']==previous_edges,'Quiesce/resume unexpectedly reset the core')
                previous_stale=observation['stale'];previous_edges=observation['reset_edges']
            require(observations[-1]['stale']==actual['stale'] and observations[-1]['reset_edges']==actual['reset_edges'],
              'Reset totals disagree with completed case observations')
        else:
            require(set(actual)==set(config['metrics']),'Unexpected inherited architectural result fields')
            for key,value in config['exact'].items():require(actual[key]==value,'Changed inherited exact gate: '+key)
            for key,value in config['minimum'].items():require(actual[key]>=value,'Vacuous inherited gate: '+key)
            cases=cases_between('CPU14_W3_CORE_CASE',passes[0],('workload','width','mode','steering','stall','events','cycles','wide_dispatch','wide_retire','fused','hits','reads','remote','cancellations','bank_waits','remote_waits','writes','replica_writes','agu','store_data','translations','cache','seed'))
            require(len(cases)==36 and {(c['workload'],c['mode'],c['steering'],c['stall']) for c in cases}==
              {(w,m,p,s) for w in range(3) for m in range(3) for p in range(2) for s in range(2)},'Incomplete inherited case product')
            require(all(c['events']==248 and c['width']==width and c['seed']==seed for c in cases),'Wrong inherited case identity')
    return actual

def coverage(raw,config,row,workspace):
    result=prior.coverage(raw,config,workspace)
    counts=result['functional'];expected=config['coverage']
    require(len(counts['ordinary'])==expected['ordinary'] and len(counts['illegal'])==expected['illegal'] and not counts['ignore'],
      'Wrong declared native functional inventory')
    require(all(v==0 for v in counts['illegal'].values()),'Illegal coverage bin hit')
    required=counts['ordinary'];inactive={}
    if row['group'] in ('inherited','reset'):
        reset={name:value for name,value in required.items() if 'policy_reset_cg' in name}
        architecture={name:value for name,value in required.items() if 'policy_reset_cg' not in name}
        require(len(reset)==38 and len(architecture)==46,'Changed inherited native product inventory')
        required,inactive=(reset,architecture) if row['group']=='reset' else (architecture,reset)
    require(all(value>0 for value in required.values()),'Unhit required native functional bin')
    require(all(value==0 for value in inactive.values()),'An inactive native product was unexpectedly sampled')
    result['qualification']={'product':row['group'],'required_ordinary':len(required),
      'hit_required':sum(value>0 for value in required.values()),'inactive_ordinary':len(inactive)}
    return result

def run_command(row,built,workspace):
    command=[str(Path(workspace)/built['binary']),'+SEED='+str(row['seed']),*row['arguments']]
    if row['group']=='uvm':command+=['+UVM_NO_RELNOTES','+verilator+seed+'+str(row['seed'])]
    if not row.get('fatal_id'):command+=['+verilator+coverage+file+'+str(Path(workspace)/'build/cpu15-policy-uvm/coverage'/(row['name']+'.dat'))]
    return command

def execute_runs(m,jobs,selected=None):
    for row in m['runs']:
        if selected and row['name'] not in selected and row['build'] not in selected:continue
        name=row['name'];built=build(m,row['build'],jobs);before=hashes(m)
        (BUILD/'coverage').mkdir(parents=True,exist_ok=True)
        raw_path=BUILD/'coverage'/(name+'.dat');raw_path.unlink(missing_ok=True)
        result=native.execute(run_command(row,built,str(ROOT)),BUILD/'logs'/(name+'.log'),900)
        require(not result['timed_out'] and result['exit_code'] in ((0,1,-6) if row.get('fatal_id') else (0,)),'Unexpected native exit: '+name)
        observed=outcome((ROOT/result['log']).read_text(),row,m['builds'][row['build']])
        info=None
        if not row.get('fatal_id'):
            require(raw_path.is_file(),'Native coverage database missing')
            raw=raw_path.read_bytes();info=coverage(raw,m['builds'][row['build']],row,str(ROOT))
            packed=raw_path.with_suffix('.dat.gz');packed.write_bytes(gzip.compress(raw,compresslevel=9,mtime=0))
            info.update({'path':rel(packed),'sha256':sha(packed)})
        require(before==hashes(m),'Sources changed during execution')
        save(BUILD/'receipts'/(name+'.json'),{'run':row,'workspace':str(ROOT),'source_hashes':before,
          'build_receipt_sha256':sha(BUILD/'builds'/(row['build']+'.json')),'binary_sha256':built['binary_sha256'],
          'execution':result,'observed':observed,'coverage':info})
        # Receipts and native coverage retain the accepted result. Generated
        # translation units, objects and precompiled headers are reproducible
        # scratch; retain only the bound simulator for subsequent seed runs.
        binary=ROOT/built['binary']
        for path in binary.parent.iterdir():
            if path!=binary:
                if path.is_dir():shutil.rmtree(path)
                else:path.unlink()
        print('CPU15_POLICY_UVM_RUN_PASS '+name,flush=True)

def collect(m,root=ROOT):
    current=hashes(m);paths=set();builds={};runs=[]
    get=lambda name:prior.safe_path(name,root)
    for name,config in m['builds'].items():
        key=rel(BUILD/'builds'/(name+'.json'));b=read(get(key));paths.add(key)
        require(b['name']==name and b['identity']['configuration']==compile_configuration(config),'Changed build configuration')
        tool=b['identity']['tool'];workspace=b['workspace'];prior.validate_tools(tool,workspace)
        values,mutation=sources(config,name);generate,link=commands(config,name,tool,workspace,b['jobs'])
        expected_hashes={p:current[p] for p in config['sources']}
        expected_hashes.update({p:d for p,d in current.items() if p.endswith('.svh')})
        if mutation:
            expected_hashes.pop(mutation['source']);expected_hashes[mutation['variant']]=mutation['variant_sha256']
            require(sha(get(mutation['variant']))==mutation['variant_sha256'],'Changed compiled RTL fault')
            paths.add(mutation['variant'])
        require(b['identity']['source_order']==values and b['identity']['source_hashes']==expected_hashes and
          b['identity']['mutation']==mutation and b['identity']['generate']==generate and b['identity']['link']==link,'Changed build recipe or source identity')
        for kind,cmd in (('generate',generate),('link',link)):
            result=b[kind];require(result['command']==cmd and result['exit_code']==0 and not result['timed_out'] and
              sha(get(result['log']))==result['log_sha256'],'Invalid successful build receipt')
            paths.add(result['log'])
        binary=rel(BUILD/'obj'/name/'simulator')
        require(b['binary']==binary and sha(get(binary))==b['binary_sha256'] and get(binary).read_bytes()[:4]==b'\x7fELF',
          'Missing or substituted native executable')
        paths.add(binary)
        builds[name]=b
    for row in m['runs']:
        key=rel(BUILD/'receipts'/(row['name']+'.json'));r=read(get(key));paths.add(key)
        b=builds[row['build']];result=r['execution'];config=m['builds'][row['build']]
        require(r['run']==row and r['source_hashes']==current and r['workspace']==b['workspace'],'Stale or relabeled execution')
        require(r['build_receipt_sha256']==sha(get(rel(BUILD/'builds'/(row['build']+'.json')))) and
          r['binary_sha256']==b['binary_sha256'],'Outcome is not bound to its compiled binary')
        require(result['command']==run_command(row,b,r['workspace']) and not result['timed_out'] and
          result['exit_code'] in ((0,1,-6) if row.get('fatal_id') else (0,)) and sha(get(result['log']))==result['log_sha256'],'Changed native execution receipt')
        require(r['observed']==outcome(get(result['log']).read_text(),row,config),'Outcome differs from raw native log')
        paths.add(result['log'])
        if row.get('fatal_id'):require(r['coverage'] is None,'Negative cannot earn functional coverage')
        else:
            info=r['coverage'];packed=get(info['path']);require(sha(packed)==info['sha256'],'Changed native coverage archive')
            actual=coverage(gzip.decompress(packed.read_bytes()),config,row,r['workspace'])
            require(info=={**actual,'path':info['path'],'sha256':sha(packed)},'Native coverage does not reproduce')
            paths.add(info['path'])
        runs.append({'name':row['name'],'group':row['group'],'width':config['width'],'seed':row['seed'],
          'observed':r['observed'],'fault_kind':row.get('fault_kind')})
    return {'schema_version':1,'cpu':15,'status':'pass','scope':m['scope'],'stage_graduation':'open',
      'source_hashes':current,'runs':runs,'artifacts':{p:{'sha256':sha(get(p)),'bytes':get(p).stat().st_size} for p in sorted(paths)}}

def publish(m):
    record=collect(m)
    with zipfile.ZipFile(ARCHIVE,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=9) as z:
        for name in record['artifacts']:z.write(ROOT/name,name)
    save(CERT,record);validate(m)

def validate(m):
    record=read(CERT)
    with tempfile.TemporaryDirectory(prefix='cpu15-policy-uvm-') as temporary:
        root=Path(temporary)
        with zipfile.ZipFile(ARCHIVE) as z:
            names=z.namelist();require(len(names)==len(set(names)) and set(names)==set(record['artifacts']),'Unexpected archive membership')
            for name in names:
                target=prior.safe_path(name,root);target.parent.mkdir(parents=True,exist_ok=True);target.write_bytes(z.read(name))
        require(collect(m,root)==record,'Published campaign is stale or altered')
    print('CPU15_POLICY_UVM_VALIDATE_PASS runs='+str(len(m['runs']))+' stage_graduation=open',flush=True)

def main():
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('action',choices=('run','build','report','validate'))
    parser.add_argument('--jobs',type=int,default=1);parser.add_argument('--select',action='append');args=parser.parse_args()
    require(args.jobs>0,'Positive build parallelism required');m=manifest()
    if args.action=='build':
        for name in m['builds']:
            if not args.select or name in args.select:build(m,name,args.jobs)
    elif args.action=='run':
        execute_runs(m,args.jobs,set(args.select) if args.select else None)
        if not args.select:publish(m)
    elif args.action=='report':publish(m)
    else:validate(m)
if __name__=='__main__':
    try:main()
    except (ValueError,OSError,KeyError) as exc:
        print('CPU15_POLICY_UVM_REJECT '+str(exc),file=sys.stderr);sys.exit(1)
