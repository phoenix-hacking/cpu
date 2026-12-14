#!/usr/bin/env python3
"""Execute and portably audit CPU6's fourth verification requirement batch."""
from __future__ import annotations
import argparse
import copy
import hashlib
import importlib.util
import itertools
import json
from pathlib import Path
import re
import resource
import shutil
import subprocess
import sys

ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'cores/cpu06/verification/backlog4'
TOPS={'litmus':'cpu06_backlog4_litmus_tb','platform':'cpu06_backlog4_platform_tb',
      'mmu':'cpu06_backlog4_mmu_tb','mmu-epoch-mutant':'cpu06_backlog4_mmu_tb'}
TIMINGS=[(1,0),(42,7),(257,31)]
SCHEDULES=[3,5,6,9,10,12]
CLOSED=['CPU06-V007','CPU06-V008','CPU06-V009','CPU06-V012','CPU06-G002','CPU06-G004']
HISTORICAL=[('cpu04-07-backlog',[6]),('cpu06-backlog-uvm',[]),
            ('cpu04-07-backlog2',[6]),('cpu04-06-backlog3',[6]),
            ('cpu06-backlog3-retry',[]),('cpu06-backlog3-responses',[])]
# Independent executable descriptions of MP, SB, LB and coherence read order.
LITMUS=[[[('W',0,1),('W',1,1)],[('R',1,0),('R',0,0)]],
        [[('W',0,1),('R',1,0)],[('W',1,1),('R',0,0)]],
        [[('R',1,0),('W',0,1)],[('R',0,0),('W',1,1)]],
        [[('W',0,1),('W',0,2)],[('R',0,0),('R',0,0)]]]

def need(ok,message):
    if not ok:raise ValueError(message)

def sha(path):return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def rel(path):return Path(path).relative_to(ROOT).as_posix()
def dump(path,value):
    path.parent.mkdir(parents=True,exist_ok=True)
    path.write_text(json.dumps(value,sort_keys=True,indent=2)+'\n')

def source_names(name):
    if name.startswith('mmu'):
        sources=['cores/cpu06/rtl/'+s+'.sv' for s in ['cpu05_pkg','cpu05_pmp','cpu05_mmu']]
        if name=='mmu-epoch-mutant':sources[-1]=rel(OUT/'mmu-epoch-mutant/cpu05_mmu.sv')
        return sources+[rel(OUT/(TOPS[name]+'.sv'))]
    manifest=json.loads((ROOT/'cores/cpu06/verification/sources.json').read_text())
    selected=[s for s in manifest['tiers']['fast']['sources'] if s!='cores/cpu06/tb/cpu06_tb.sv']
    selected.append(rel(OUT/(TOPS[name]+'.sv')))
    return selected

def source_hashes(name):
    manifest=json.loads((ROOT/'cores/cpu06/verification/sources.json').read_text())
    names=source_names(name)+['cores/cpu06/verification/sources.json']
    for pattern in manifest['tiers']['fast']['assets']:
        names.extend(rel(p) for p in ROOT.glob(pattern) if p.is_file())
    return {p:sha(ROOT/p) for p in sorted(set(names))}

def execute(command,path,metadata,timeout=3600):
    def limits():resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    path.parent.mkdir(parents=True,exist_ok=True)
    with path.open('w') as stream:
        stream.write('COMMAND '+json.dumps(command)+'\n')
        stream.write('PROVENANCE '+json.dumps(metadata,sort_keys=True)+'\n')
        stream.flush()
        result=subprocess.run(command,cwd=ROOT,stdout=stream,stderr=subprocess.STDOUT,
                              timeout=timeout,preexec_fn=limits)
    return result.returncode

def body(text,command,metadata):
    prefix='COMMAND '+json.dumps(command)+'\nPROVENANCE '+json.dumps(metadata,sort_keys=True)+'\n'
    need(text.startswith(prefix),'raw execution command/provenance differs')
    return text[len(prefix):]

def generation(name,tool,directory):
    return [tool,'--cc','--exe','--main','--timing','--assert','-Wall',
            '-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM','-Wno-PINCONNECTEMPTY',
            '--output-split-cfuncs','500','--output-groups','24',
            '--top-module',TOPS[name],*source_names(name),'--Mdir',directory,'-o','sim']

def linkage(name,directory,jobs):
    return ['make','-C',directory,'-f','V'+TOPS[name]+'.mk','-j',str(jobs),
            'OPT_FAST=-O1','OPT_SLOW=-O0','CXXFLAGS=-std=c++20']

def check_build(name,built):
    need(built['source_hashes']==source_hashes(name),'build source fingerprint changed')
    need(built['top']==TOPS[name] and built['generation_exit']==0 and built['compilation_exit']==0,'invalid build result')
    directory=str(ROOT/'build/cpu06/backlog4'/name)
    need(built['generation']==generation(name,built['tool'],built['directory']),'compiler command changed')
    need(built['compilation']==linkage(name,built['directory'],built['jobs']),'linker command changed')
    need(re.fullmatch('[a-f0-9]{64}',built['binary_sha256']) is not None,'missing executable identity')
    need(built['version'].startswith('Verilator 5.054 '),'wrong compiler version')
    metadata={'source_hashes':built['source_hashes'],'top':TOPS[name]}
    for kind in ['generation','compilation']:
        path=ROOT/built[kind+'_log']
        need(sha(path)==built[kind+'_log_sha256'],'build log changed')
        body(path.read_text(),built[kind],metadata)
    return ROOT/'build/cpu06/backlog4'/name/'sim'

def build(name,tool,jobs):
    path=OUT/(name+'-build.json')
    if path.is_file():
        built=json.loads(path.read_text())
        try:
            binary=check_build(name,built)
            if binary.is_file() and sha(binary)==built['binary_sha256'] and built['tool']==tool:
                print('REUSE CPU06 '+name+' source-bound executable',flush=True)
                return binary,built
        except (ValueError,KeyError,FileNotFoundError):pass
    directory=ROOT/'build/cpu06/backlog4'/name;directory.mkdir(parents=True,exist_ok=True)
    sources=source_hashes(name);metadata={'source_hashes':sources,'top':TOPS[name]}
    gen=generation(name,tool,str(directory));link=linkage(name,str(directory),jobs)
    gen_log=OUT/(name+'-generate.log');link_log=OUT/(name+'-compile.log')
    print('BUILD CPU06 '+name,flush=True)
    first=execute(gen,gen_log,metadata)
    need(first==0,'generation failed: '+str(gen_log))
    second=execute(link,link_log,metadata)
    need(second==0,'compilation failed: '+str(link_log))
    need(source_hashes(name)==sources,'sources changed during build')
    binary=directory/'sim'
    built={'source_hashes':sources,'top':TOPS[name],'tool':tool,'jobs':jobs,
           'directory':str(directory),'generation':gen,'compilation':link,
           'generation_exit':first,'compilation_exit':second,
           'generation_log':rel(gen_log),'generation_log_sha256':sha(gen_log),
           'compilation_log':rel(link_log),'compilation_log_sha256':sha(link_log),
           'binary_sha256':sha(binary),
           'version':subprocess.check_output([tool,'--version'],text=True).strip(),
           'cxx':subprocess.check_output(['c++','--version'],text=True).splitlines()[0]}
    dump(path,built)
    # Generated host sources/objects are reproducible; raw evidence lives in OUT.
    for item in directory.iterdir():
        if item.name!='sim':
            if item.is_dir():shutil.rmtree(item)
            else:item.unlink()
    return binary,built

def expected_litmus(test,schedule):
    memory=[0,0];position=[0,0];observed=[[0,0],[0,0]]
    for step in range(4):
        hart=(SCHEDULES[schedule]>>step)&1;index=position[hart]
        operation,address,value=LITMUS[test][hart][index]
        if operation=='W':memory[address]=value
        else:observed[hart][index]=memory[address]
        position[hart]+=1
    return [*observed[0],*observed[1],*memory]

def positive_litmus(text,seed,delay):
    need(not re.search(r'%(?:Error|Fatal):|UVM_(?:ERROR|FATAL)|CPU06_B4_LITMUS_DEBUG',text),'positive simulator error or debug truncation')
    pattern=(r'^CPU06_B4_LITMUS_CELL id=(\d+) litmus=(\d+) ordering=(\d+) cache_x=(\d+) cache_y=(\d+) schedule=(\d+) '
             r'r00=(\d+) r01=(\d+) r10=(\d+) r11=(\d+) final_x=(\d+) final_y=(\d+) events=(\d+) checks=(\d+)$')
    matches=list(re.finditer(pattern,text,re.M))
    expected=list(itertools.product(range(4),range(5),range(6),range(6),range(6)))
    need(len(matches)==4320,'missing or duplicated litmus cells')
    coverage={};events=checks=0
    for identity,(match,configuration) in enumerate(zip(matches,expected)):
        values=[int(n) for n in match.groups()]
        need(values[:6]==[identity,*configuration],'litmus identity/configuration/order changed')
        test,ordering,cache_x,cache_y,schedule=configuration
        need(values[6:12]==expected_litmus(test,schedule),'litmus outcomes disagree with independent SC enumeration')
        # Nine startup retirements plus 36 pointer/handshake/completion and
        # 18 operation/rendezvous retirements, before optional cache priming,
        # four explicit fences and additional polling retries.
        priming=sum(2 if kind==3 else (0 if kind==0 else 1) for kind in (cache_x,cache_y))
        minimum=63+priming+(4 if ordering==1 else 0)
        need(values[12]>=minimum and values[13]>=100,'vacuous actual-core program')
        events+=values[12];checks+=values[13]
        key='/'.join(map(str,[test,ordering,cache_x,cache_y,*values[6:10]]))
        coverage[key]=coverage.get(key,0)+1
    summary=f'CPU06_B4_LITMUS_PASS cases=4320 events={events} checks={checks} seed={seed} delay={delay}'
    need(text.splitlines().count(summary)==1,'missing or incorrect aggregate litmus summary')
    finishes=list(re.finditer(r'^- [^\n]+: Verilog \$finish$',text,re.M))
    need(len(finishes)==1 and matches[-1].end()<text.index(summary)<finishes[0].start(),'truncated or reordered simulator completion')
    need(len(re.findall(r'^CPU06_B4_LITMUS_CELL',text,re.M))==4320,'malformed extra litmus observation')
    return {'cases':4320,'events':events,'checks':checks,'coverage':coverage}

def negative(text,code,diagnostic):
    fatals=re.findall(r'^\[\d+\] %Fatal: ([^:\n]+):(\d+): Assertion failed in ([^:\n]+): ([^\n]+)$',text,re.M)
    need(code==1 and len(fatals)==1 and text.count('%Fatal:')==1,'negative did not fail at exactly one assertion')
    file,line,scope,found=fatals[0]
    need(found==diagnostic and 'cpu06_backlog4_' in file and 'cpu06_backlog4_' in scope,'wrong rejecting assertion')
    errors=re.findall(r'^%Error: ([^\n]+)$',text,re.M)
    need(len(errors)==1 and text.count('%Error:')==1 and errors[0].endswith(file+':'+line+': Verilog $stop'),'unrelated simulator error')
    need(not re.search(r'CPU06_B4_\w+_PASS|Verilog \$finish',text),'negative includes successful termination')

def run_litmus(tool,jobs):
    binary,built=build('litmus',tool,jobs);runs=[]
    for seed,delay in TIMINGS:
        command=[str(binary),f'+SEED={seed}',f'+MAX_DELAY={delay}']
        metadata={'source_hashes':built['source_hashes'],'binary_sha256':built['binary_sha256']}
        log=OUT/f'litmus-seed{seed}-delay{delay}.log'
        checked=None
        if log.is_file():
            try:checked=positive_litmus(body(log.read_text(),command,metadata),seed,delay)
            except ValueError:pass
        if checked is None:
            code=execute(command,log,metadata)
            need(code==0,'litmus simulation failed: '+str(log))
            checked=positive_litmus(body(log.read_text(),command,metadata),seed,delay)
        else:code=0
        runs.append({'command':command,'metadata':metadata,'seed':seed,'delay':delay,
                     'log':rel(log),'log_sha256':sha(log),'exit':code,'observations':checked})
        print('PASS CPU06 litmus '+str(seed)+'/'+str(delay)+' 4320 program cells',flush=True)
    command=[str(binary),'+SEED=1','+MAX_DELAY=0','+CORRUPT_RESULT']
    metadata={'source_hashes':built['source_hashes'],'binary_sha256':built['binary_sha256']}
    log=OUT/'litmus-negative-result.log';code=execute(command,log,metadata)
    negative(body(log.read_text(),command,metadata),code,'CPU06_B4_LITMUS_RESULT')
    rejected={'command':command,'metadata':metadata,'log':rel(log),'log_sha256':sha(log),'exit':code}
    dump(OUT/'litmus-results.json',{'schema_version':1,'cpu':6,'requirement':'CPU06-V007',
                                  'status':'pass','build':built,'runs':runs,'negative':rejected})

def check_litmus():
    result=json.loads((OUT/'litmus-results.json').read_text());built=result['build']
    check_build('litmus',built)
    need(result['schema_version']==1 and result['cpu']==6 and result['status']=='pass' and result['requirement']=='CPU06-V007','wrong result identity')
    need([(r['seed'],r['delay']) for r in result['runs']]==TIMINGS,'required timing campaign omitted')
    metadata={'source_hashes':built['source_hashes'],'binary_sha256':built['binary_sha256']}
    for run,(seed,delay) in zip(result['runs'],TIMINGS):
        need(run['exit']==0 and run['metadata']==metadata,'invalid run provenance')
        need(run['command']==[built['directory']+'/sim',f'+SEED={seed}',f'+MAX_DELAY={delay}'],'run command changed')
        path=ROOT/run['log'];need(sha(path)==run['log_sha256'],'raw simulator log changed')
        checked=positive_litmus(body(path.read_text(),run['command'],metadata),seed,delay)
        need(checked==run['observations'],'reported observations differ from execution')
    rejected=result['negative'];path=ROOT/rejected['log']
    need(rejected['metadata']==metadata and sha(path)==rejected['log_sha256'],'negative execution identity changed')
    need(rejected['command']==[built['directory']+'/sim','+SEED=1','+MAX_DELAY=0','+CORRUPT_RESULT'],'negative command changed')
    negative(body(path.read_text(),rejected['command'],metadata),rejected['exit'],'CPU06_B4_LITMUS_RESULT')
    print('PASS CPU06 V007: 12960 actual-core litmus cells and exact checker negative',flush=True)
    return result

def finish(text,name,summary,last):
    need(not re.search(r'%(?:Error|Fatal):|UVM_(?:ERROR|FATAL)|CPU06_B4_\w+_DEBUG',text),'positive simulator error or debug truncation')
    need(text.splitlines().count(summary)==1,'missing or incorrect '+name+' summary')
    endings=list(re.finditer(r'^- [^\n]+: Verilog \$finish$',text,re.M))
    need(len(endings)==1 and last<text.index(summary)<endings[0].start(),'truncated or reordered '+name+' completion')

def positive_platform(text,seed,delay):
    pattern=(r'^CPU06_B4_PLATFORM_CELL id=(\d+) target=(\d+) scope=(\d+) global=(\d+) asid=(\d+) '
             r'representation=(\d+) fence_order=(\d+) events=(\d+) checks=(\d+) old=1 new=2 ipi=1$')
    matches=list(re.finditer(pattern,text,re.M));events=checks=0
    expected=list(itertools.product(range(2),range(4),range(3),[0,37],range(3),range(3)))
    need(len(matches)==432 and len(re.findall(r'^CPU06_B4_PLATFORM_CELL',text,re.M))==432,'platform cells missing, duplicated, or malformed')
    for identity,(match,configuration) in enumerate(zip(matches,expected)):
        values=list(map(int,match.groups()))
        need(values[:7]==[identity,*configuration],'platform case identity/configuration/order changed')
        need(values[7]>=250 and values[8]>=10000,'vacuous full-core platform program')
        events+=values[7];checks+=values[8]
    finish(text,'platform',f'CPU06_B4_PLATFORM_PASS cases=432 events={events} checks={checks} seed={seed} delay={delay}',matches[-1].end())
    return {'cases':432,'events':events,'checks':checks,'old_code_retirements':432,
            'new_code_retirements':864,'interrupts':432}

def positive_mmu(text,seed,delay):
    pattern=(r'^CPU06_B4_MMU_CELL id=(\d+) target=(\d+) scope=(\d+) global=(\d+) asid=(\d+) '
             r'page=(\d+) phase=(\d+) ipi=(\d+) state=(\d+) level=(\d+) restarts=(\d+) requests=(\d+) checks=(\d+)$')
    matches=list(re.finditer(pattern,text,re.M));requests=checks=0
    expected=list(itertools.product(range(2),range(4),range(3),[0,37],[1,7],range(8),[0,3,11]))
    need(len(matches)==2304 and len(re.findall(r'^CPU06_B4_MMU_CELL',text,re.M))==2304,'MMU cells missing, duplicated, or malformed')
    for identity,(match,configuration) in enumerate(zip(matches,expected)):
        values=list(map(int,match.groups()));phase=configuration[5]
        need(values[:8]==[identity,*configuration],'MMU case identity/configuration/order changed')
        state=0 if phase==0 else (3 if phase==7 else (1 if phase%2 else 2))
        level=0 if phase in (0,7) else 2-(phase-1)//2
        need(values[8:11]==[state,level,int(phase in range(1,7))],'pending-walk phase/restart witness differs')
        need(values[11]>=3 and values[12]>=12,'vacuous production MMU case')
        requests+=values[11];checks+=values[12]
    finish(text,'mmu',f'CPU06_B4_MMU_PASS cases=2304 requests={requests} checks={checks} seed={seed} delay={delay}',matches[-1].end())
    return {'cases':2304,'requests':requests,'checks':checks,'pending_walk_cells':1728}

VALIDATORS={'platform':positive_platform,'mmu':positive_mmu}
NEGATIVES={'platform':[('CORRUPT_CODE','CPU06_CORE_CHECK CPU06_B4_CODE_VERSION'),
                       ('CORRUPT_ACK','CPU06_CORE_CHECK CPU06_B4_ACK_ORDER')],
           'mmu':[('CORRUPT_TRANSLATION','CPU06_B4_MMU_NEW_MAPPING')]}

def run_matrix(name,tool,jobs):
    binary,built=build(name,tool,jobs);runs=[];rejected=[]
    metadata={'source_hashes':built['source_hashes'],'binary_sha256':built['binary_sha256']}
    for seed,delay in TIMINGS:
        command=[str(binary),f'+SEED={seed}',f'+MAX_DELAY={delay}']
        log=OUT/f'{name}-seed{seed}-delay{delay}.log';checked=None
        if log.is_file():
            try:checked=VALIDATORS[name](body(log.read_text(),command,metadata),seed,delay)
            except ValueError:pass
        if checked is None:
            code=execute(command,log,metadata);need(code==0,name+' simulation failed: '+str(log))
            checked=VALIDATORS[name](body(log.read_text(),command,metadata),seed,delay)
        else:code=0
        runs.append({'command':command,'metadata':metadata,'seed':seed,'delay':delay,
                     'log':rel(log),'log_sha256':sha(log),'exit':code,'observations':checked})
        print(f'PASS CPU06 {name} {seed}/{delay}: '+str(checked['cases'])+' executed cells',flush=True)
    for option,diagnostic in NEGATIVES[name]:
        command=[str(binary),'+SEED=1','+MAX_DELAY=0','+'+option]
        log=OUT/f'{name}-negative-{option.lower()}.log';code=execute(command,log,metadata)
        negative(body(log.read_text(),command,metadata),code,diagnostic)
        rejected.append({'command':command,'metadata':metadata,'log':rel(log),'log_sha256':sha(log),'exit':code,
                         'option':option,'diagnostic':diagnostic})
    dump(OUT/(name+'-results.json'),{'schema_version':1,'cpu':6,'status':'pass','build':built,
                                  'matrix':name,'runs':runs,'negatives':rejected})

def check_matrix(name):
    result=json.loads((OUT/(name+'-results.json')).read_text());built=result['build'];check_build(name,built)
    need(result['schema_version']==1 and result['cpu']==6 and result['status']=='pass' and result['matrix']==name,'wrong matrix result identity')
    need([(r['seed'],r['delay']) for r in result['runs']]==TIMINGS,'required matrix timing campaign omitted')
    metadata={'source_hashes':built['source_hashes'],'binary_sha256':built['binary_sha256']}
    for run,(seed,delay) in zip(result['runs'],TIMINGS):
        need(run['exit']==0 and run['metadata']==metadata,'invalid matrix run provenance')
        need(run['command']==[built['directory']+'/sim',f'+SEED={seed}',f'+MAX_DELAY={delay}'],'matrix command changed')
        path=ROOT/run['log'];need(sha(path)==run['log_sha256'],'matrix raw log changed')
        need(VALIDATORS[name](body(path.read_text(),run['command'],metadata),seed,delay)==run['observations'],'matrix observations changed')
    need([(r['option'],r['diagnostic']) for r in result['negatives']]==NEGATIVES[name],'missing exact checker negatives')
    for rejected in result['negatives']:
        path=ROOT/rejected['log']
        need(rejected['metadata']==metadata and sha(path)==rejected['log_sha256'],'negative provenance changed')
        need(rejected['command']==[built['directory']+'/sim','+SEED=1','+MAX_DELAY=0','+'+rejected['option']],'negative command changed')
        negative(body(path.read_text(),rejected['command'],metadata),rejected['exit'],rejected['diagnostic'])
    print('PASS CPU06 '+name+': all three timing profiles and exact checker negatives',flush=True)
    return result

def mutant_text():
    original=(ROOT/'cores/cpu06/rtl/cpu05_mmu.sv').read_text()
    anchor='if(sfence_i || walk_epoch!=epoch)begin'
    need(original.count(anchor)==1,'MMU epoch mutation anchor changed')
    return original.replace(anchor,"if(1'b0)begin",1)

def run_mutant(tool,jobs):
    path=OUT/'mmu-epoch-mutant/cpu05_mmu.sv';path.parent.mkdir(exist_ok=True);path.write_text(mutant_text())
    binary,built=build('mmu-epoch-mutant',tool,jobs)
    metadata={'source_hashes':built['source_hashes'],'binary_sha256':built['binary_sha256']}
    command=[str(binary),'+SEED=1','+MAX_DELAY=0'];log=OUT/'mmu-epoch-mutant.log'
    code=execute(command,log,metadata)
    negative(body(log.read_text(),command,metadata),code,'CPU06_B4_MMU_OLD_WALK_RESTARTED')
    dump(OUT/'mmu-epoch-mutant.json',{'status':'rejected','build':built,'command':command,
          'metadata':metadata,'exit':code,'log':rel(log),'log_sha256':sha(log),
          'production_source':'cores/cpu06/rtl/cpu05_mmu.sv',
          'production_sha256':sha(ROOT/'cores/cpu06/rtl/cpu05_mmu.sv'),
          'diagnostic':'CPU06_B4_MMU_OLD_WALK_RESTARTED'})

def check_mutant():
    need((OUT/'mmu-epoch-mutant/cpu05_mmu.sv').read_text()==mutant_text(),'mutation is not the exact production epoch-guard deletion')
    result=json.loads((OUT/'mmu-epoch-mutant.json').read_text());built=result['build']
    check_build('mmu-epoch-mutant',built)
    need(result['production_source']=='cores/cpu06/rtl/cpu05_mmu.sv' and
         result['production_sha256']==sha(ROOT/result['production_source']),'mutated production identity changed')
    metadata={'source_hashes':built['source_hashes'],'binary_sha256':built['binary_sha256']}
    need(result['status']=='rejected' and result['metadata']==metadata and result['diagnostic']=='CPU06_B4_MMU_OLD_WALK_RESTARTED','invalid mutation result')
    need(result['command']==[built['directory']+'/sim','+SEED=1','+MAX_DELAY=0'],'mutation command changed')
    path=ROOT/result['log'];need(sha(path)==result['log_sha256'],'mutation log changed')
    negative(body(path.read_text(),result['command'],metadata),result['exit'],'CPU06_B4_MMU_OLD_WALK_RESTARTED')
    print('PASS CPU06 MMU production epoch-guard mutation rejected at required walk-restart oracle',flush=True)
    return result

def load_module(name):
    specification=importlib.util.spec_from_file_location(name,ROOT/'tools'/(name+'.py'))
    module=importlib.util.module_from_spec(specification);specification.loader.exec_module(module)
    return module

def check_scope():
    requirements=json.loads((ROOT/'cores/cpu06/verification/requirements.json').read_text())
    projection={r['id']:{k:r[k] for k in ['title','required_interactions']} for r in requirements['requirements']}
    need(projection==json.loads((OUT/'original-scope.json').read_text()),'original requirement identifiers/titles/interactions changed')
    review=json.loads((OUT/'scope-review.json').read_text())
    need(review['status']=='reviewed' and review['reviewer'] and review['author']!=review['reviewer'],'missing independent scope review')
    need(set(review['requirements'])=={'CPU06-V007','CPU06-V008','CPU06-V009','CPU06-V012'},'incomplete reviewed scope exclusions')
    for path,digest in review['source_hashes'].items():need(sha(ROOT/path)==digest,'reviewed structural source changed')
    need(review['readme_sha256']==sha(OUT/'README.md'),'reviewed scope explanation changed')
    for rid,items in review['requirements'].items():
        need(items and all(item.get('reason') and item.get('anchors') for item in items),'unexplained scope exclusion '+rid)
    return requirements

def component_checks():
    litmus=check_litmus();platform=check_matrix('platform');mmu=check_matrix('mmu');mutant=check_mutant()
    code=load_module('cpu06-backlog4-code').check()
    regression=load_module('cpu06-backlog4-regression').check()
    stress=load_module('cpu06-backlog4-stress').check()
    boot=load_module('cpu06-backlog4-stress-boot').check()
    need(isinstance(stress,dict) and isinstance(stress.get('cells'),dict) and stress['cells'],'missing actual pressure cells')
    need(isinstance(boot,dict) and isinstance(boot.get('cells'),dict) and boot['cells'],'missing actual boot integration cross')
    for name,arguments in HISTORICAL:load_module(name).check(*arguments)
    return {'litmus':litmus,'platform':platform,'mmu':mmu,'mutant':mutant,'code':code,'regression':regression,'stress':stress,'boot':boot}

def derived_cells(components):
    cells={rid:[] for rid in CLOSED}
    for run in components['litmus']['runs']:
        cells['CPU06-V007'] += [f"litmus/{run['seed']}/{run['delay']}/"+key for key in sorted(run['observations']['coverage'])]
    platform=[];mmu=[]
    for seed,delay in TIMINGS:
        platform += [f'platform/{seed}/{delay}/'+('/'.join(map(str,configuration)))
                     for configuration in itertools.product(range(2),range(4),range(3),[0,37],range(3),range(3))]
        mmu += [f'mmu/{seed}/{delay}/'+('/'.join(map(str,configuration)))
                for configuration in itertools.product(range(2),range(4),range(3),[0,37],[1,7],range(8),[0,3,11])]
    cells['CPU06-V008']=platform+mmu;cells['CPU06-V009']=platform
    cells['CPU06-V009'] += [f'code/{seed}/{delay}/'+('/'.join(map(str,configuration))) for seed,delay in TIMINGS
                           for configuration in itertools.product(range(2),range(3),range(3))]
    cells['CPU06-V012']=['stress/'+key for key in sorted(components['stress']['cells'])]+['boot/'+key for key in sorted(components['boot']['cells'])]
    cells['CPU06-G002']=['canonical/'+v['contract']['name'] for v in components['regression']['runs']]
    cells['CPU06-G002'] += [f'new/{name}/{seed}/{delay}' for name in ['litmus','platform','mmu','code'] for seed,delay in TIMINGS]
    cells['CPU06-G002'] += ['new/stress','new/stress-boot','negative/litmus-result','negative/platform-code','negative/platform-ack',
                           'negative/mmu-result','negative/mmu-epoch-guard','negative/code-word-flush','negative/code-new-decode']
    cells['CPU06-G004']=[f'scenario/CPU06-V{index:03d}' for index in range(1,13)]
    return {rid:sorted(values) for rid,values in cells.items()}

def inventory():
    return {rel(path):sha(path) for path in sorted(OUT.rglob('*')) if path.is_file() and
            path!=OUT/'results.json' and path!=OUT/'self-tests.json'}

def combined_observations(components,requirements):
    observed={key:1 for values in requirements.values() for key in values}
    for run in components['litmus']['runs']:
        for key,count in run['observations']['coverage'].items():
            observed[f"litmus/{run['seed']}/{run['delay']}/"+key]=count
    return dict(sorted(observed.items()))

def audit_sources(components):
    sources={}
    for name in ['litmus','platform','mmu','mutant','code']:
        sources.update(components[name]['build']['source_hashes'])
    for item in components['regression']['builds'].values():sources.update(item['manifest']['inputs']['source_hashes'])
    for name in ['cpu06-backlog4','cpu06-backlog4-code','cpu06-backlog4-regression','cpu06-backlog4-stress',
                 'cpu06-backlog4-stress-boot',*[n for n,_ in HISTORICAL]]:
        path='tools/'+name+'.py';sources[path]=sha(ROOT/path)
    for path in ['tools/evidence.py','tools/advanced.py','cores/cpu06/verification/backlog4/README.md',
                 'cores/cpu06/verification/backlog4/original-scope.json','cores/cpu06/verification/backlog4/scope-review.json']:
        sources[path]=sha(ROOT/path)
    return dict(sorted(sources.items()))

def scenario_inventory(requirements,cells,prospective=False):
    scenarios={}
    for row in requirements['requirements']:
        if not row['id'].startswith('CPU06-V'):continue
        rid=row['id'];new=rid in cells
        need(prospective and new or row['status']=='checked','mandatory scenario remains open: '+rid)
        if new:
            interactions=[{'interaction':interaction,'path':rel(OUT/'results.json'),
                           'required_cells':cells[rid],'hit_cells':cells[rid]} for interaction in row['required_interactions']]
        else:interactions=row.get('interaction_evidence',[])
        need([v['interaction'] for v in interactions]==row['required_interactions'],'scenario interactions missing: '+rid)
        for item in interactions:
            need(item['required_cells'] and set(item['required_cells'])<=set(item['hit_cells']),'scenario has uncovered mandatory cells: '+rid)
        scenarios[rid]={'title':row['title'],'required_interactions':row['required_interactions'],
                        'interaction_evidence':interactions}
    need(len(scenarios)==12,'incomplete CPU06 scenario inventory')
    return scenarios

def component_reports():
    return {name:rel(OUT/path) for name,path in {'litmus':'litmus-results.json','platform':'platform-results.json',
         'mmu':'mmu-results.json','mutant':'mmu-epoch-mutant.json','code':'code-results.json',
         'stress':'stress-results.json','boot':'stress-boot-results.json','regression':'regression/results.json'}.items()}

def seal():
    requirements=check_scope();components=component_checks();cells=derived_cells(components)
    result={'schema_version':1,'cpu':6,'status':'pass','closed_requirements':CLOSED,
            'requirements':cells,'cells':combined_observations(components,cells),
            'defined':len(combined_observations(components,cells)),'unhit':[],
            'scenario_inventory':scenario_inventory(requirements,cells,True),
            'source_hashes':audit_sources(components),'artifact_hashes':inventory(),
            'component_reports':component_reports(),
            'remaining_open':['CPU06-G007','CPU06-G008','CPU06-G009']}
    for row in requirements['requirements']:
        if row['id'] not in CLOSED:continue
        row['status']='checked';row['open']=[];row['inapplicability_reason']=None
        row['evidence']=[{'kind':'coverage','path':rel(OUT/'results.json'),
                         'detail':'Executed production RTL, complete enumerated finite cells, independent architectural/coherence/outcome oracles, exact negative controls and portable current-source raw-log validation. Check: python3 tools/cpu06-backlog4.py check. Supported-contract exclusions and independent review are retained in backlog4/README.md and scope-review.json.'},
                        {'kind':'source','path':rel(OUT/'README.md'),'detail':'Finite domains, implementation boundaries, complete inherited/stage regression, reproduction commands and explicit limitations; original requirement scope preserved.'}]
        row['interaction_evidence']=[{'interaction':interaction,'path':rel(OUT/'results.json'),
             'required_cells':cells[row['id']],'hit_cells':cells[row['id']]} for interaction in row['required_interactions']]
    (ROOT/'cores/cpu06/verification/requirements.json').write_text(json.dumps(requirements,indent=2)+'\n')
    dump(OUT/'results.json',result)
    check_all(result,components)

def check_all(result=None,components=None):
    requirements=check_scope()
    if result is None:result=json.loads((OUT/'results.json').read_text())
    need(result['schema_version']==1 and result['cpu']==6 and result['status']=='pass','wrong CPU06 closure identity')
    need(result['closed_requirements']==CLOSED and result['remaining_open']==['CPU06-G007','CPU06-G008','CPU06-G009'],'changed closure scope')
    need(result['component_reports']==component_reports(),'missing or changed complete component report inventory')
    need(result['artifact_hashes']==inventory(),'missing/changed closure artifact')
    if components is None:components=component_checks()
    need(result['source_hashes']==audit_sources(components),'stale CPU06 audit source snapshot')
    cells=derived_cells(components);observed=combined_observations(components,cells)
    need(result['requirements']==cells and result['cells']==observed and result['defined']==len(observed) and result['unhit']==[],
         'claimed interaction domain/counts differ from executed product')
    need(result['scenario_inventory']==scenario_inventory(requirements,cells),'scenario inventory changed')
    rows={row['id']:row for row in requirements['requirements']}
    for rid in CLOSED:
        row=rows[rid]
        need(row['status']=='checked' and row['open']==[],'closed requirement reopened or retains unmet obligations')
        expected=[{'interaction':interaction,'path':rel(OUT/'results.json'),'required_cells':cells[rid],
                   'hit_cells':cells[rid]} for interaction in row['required_interactions']]
        need(row.get('interaction_evidence')==expected,'ledger required/hit domain differs: '+rid)
    need([row['id'] for row in requirements['requirements'] if row['status']=='open']==result['remaining_open'],'unexpected CPU06 open requirements')
    print('PASS CPU06 backlog4: six original closures; every V001–V012 scenario; all 24 original runs; three graduation gates remain open',flush=True)
    return result

def self_test():
    count=0
    def reject(operation,label):
        nonlocal count
        try:operation()
        except (ValueError,KeyError,TypeError,OSError):count+=1
        else:raise ValueError('damaged evidence accepted: '+label)
    components=component_checks();complete=check_all(components=components)
    for field in ['cpu','status','closed_requirements','cells','requirements','defined','unhit','scenario_inventory','source_hashes','artifact_hashes','remaining_open','component_reports']:
        damaged=copy.deepcopy(complete);damaged[field]=None
        reject(lambda d=damaged:check_all(d,components),'umbrella/'+field)
    for name in ['litmus','platform','mmu']:
        result=check_litmus() if name=='litmus' else check_matrix(name)
        validator=positive_litmus if name=='litmus' else VALIDATORS[name]
        run=result['runs'][0];text=body((ROOT/run['log']).read_text(),run['command'],run['metadata'])
        cell=re.search(r'^CPU06_B4_\w+_CELL[^\n]*\n',text,re.M).group()
        for label,damaged in [('missing-cell',text.replace(cell,'',1)),('duplicate-cell',cell+text),
                              ('wrong-case',text.replace('id=0 ','id=9999 ',1)),
                              ('missing-finish',re.sub(r'^- [^\n]+: Verilog \$finish\n','',text,flags=re.M)),
                              ('unexpected-error',text+'\n%Error: unrelated failure\n'),
                              ('debug-truncation',text+'\nCPU06_B4_'+name.upper()+'_DEBUG cases=1\n')]:
            reject(lambda d=damaged:validator(d,run['seed'],run['delay']),name+'/'+label)
        bad=copy.deepcopy(result['build']);key=next(iter(bad['source_hashes']));bad['source_hashes'][key]='0'*64
        reject(lambda:check_build(name,bad),name+'/changed-source')
        bad=copy.deepcopy(result['build']);bad['generation'].append('--no-assert')
        reject(lambda:check_build(name,bad),name+'/changed-compiler-command')
        negatives=[(result['negative'],'CPU06_B4_LITMUS_RESULT')] if name=='litmus' else [(n,n['diagnostic']) for n in result['negatives']]
        for run,diagnostic in negatives:
            text=body((ROOT/run['log']).read_text(),run['command'],run['metadata'])
            for label,damaged,code in [('wrong-diagnostic',text.replace(diagnostic,'WRONG_CHECKER'),run['exit']),
                                       ('extra-error',text+'\n%Error: unrelated failure\n',run['exit']),
                                       ('wrong-exit',text,0),('success-after-fatal',text+'\n- fake.sv:1: Verilog $finish\n',run['exit'])]:
                reject(lambda d=damaged,c=code,s=diagnostic:negative(d,c,s),name+'/'+label)
    # Modify raw observed values while preserving the cell's well-formed shape.
    result=json.loads((OUT/'litmus-results.json').read_text());run=result['runs'][0]
    text=body((ROOT/run['log']).read_text(),run['command'],run['metadata'])
    reject(lambda:positive_litmus(text.replace('r00=0 ','r00=8 ',1),run['seed'],run['delay']),'independent-outcome-oracle')
    load_module('cpu06-backlog4-regression').self_test()
    load_module('cpu06-backlog4-code').self_test()
    load_module('cpu06-backlog4-stress').self_test()
    load_module('cpu06-backlog4-stress-boot').self_test()
    check_mutant()
    print(f'PASS CPU06 backlog4 damaged-evidence controls={count}; canonical archive controls also passed',flush=True)

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action',choices=['build-litmus','run-litmus','check-litmus','build-platform','build-mmu',
                                         'run-platform','check-platform','run-mmu','check-mmu',
                                         'run-mutant','check-mutant','seal','check','self-test'])
    parser.add_argument('--jobs',type=int,default=1)
    parser.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'))
    args=parser.parse_args();OUT.mkdir(exist_ok=True,parents=True)
    if args.action=='seal':seal()
    elif args.action=='check':check_all()
    elif args.action=='self-test':self_test()
    elif args.action.startswith('build-'):build(args.action[6:],args.verilator,args.jobs)
    elif args.action=='run-litmus':run_litmus(args.verilator,args.jobs)
    elif args.action=='check-litmus':check_litmus()
    elif args.action=='run-mutant':run_mutant(args.verilator,args.jobs)
    elif args.action=='check-mutant':check_mutant()
    elif args.action.startswith('run-'):run_matrix(args.action[4:],args.verilator,args.jobs)
    else:check_matrix(args.action[6:])

if __name__=='__main__':
    try:main()
    except (ValueError,KeyError,OSError,subprocess.SubprocessError) as exc:
        print('FAIL CPU06 backlog4: '+str(exc),file=sys.stderr);raise SystemExit(2)
