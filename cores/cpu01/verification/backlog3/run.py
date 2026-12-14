#!/usr/bin/env python3
"""Execute and portably audit CPU1 ISA/protocol simulation and formal evidence."""
from __future__ import annotations
import argparse,importlib.util,itertools,json,os,re,subprocess,sys
from collections import Counter
from pathlib import Path
HERE=Path(__file__).resolve().parent;ROOT=HERE.parents[3];STAGE=HERE.parents[1]
spec=importlib.util.spec_from_file_location('early3_evidence',ROOT/'tools/early3-evidence.py');E=importlib.util.module_from_spec(spec);spec.loader.exec_module(E)
TOP='cpu01_backlog3_tb';RESULT=HERE/'results.json'
FLAGS=['-Wno-UNUSEDPARAM','-Wno-UNUSEDSIGNAL','-Wno-DECLFILENAME','-Wno-WIDTHTRUNC','-Wno-PROCASSINIT']
TARGETS=['CPU01-V001','CPU01-V003','CPU01-V009','CPU01-G005','CPU01-G008']
BASE='c65d31e5dd808f1744baeabf698baafdb55064f8'
VALUES=[0,1,0xffffffff,0x80000000,0x7fffffff,31,32,0xfffffffe,0x80000001,0x7ffffffe,0xffff,0xffff0000]
EDGES=[(0,0),(0,1),(1,1),(1,2),(1,5),(2,0),(2,3),(2,5),(3,3),(3,4),(4,4),(4,0),(4,5),(5,5)]
WITNESSES=['state-fetch-req','state-fetch-rsp','state-execute','state-data-req','state-data-rsp','state-halted','alu-nonzero-destination','alu-zero-destination','branch-taken','branch-untaken','branch-misalignment','store-request','load-request','held-request','delayed-owned-response','owned-retirement']+[f'edge-{a}-{b}' for a,b in EDGES]+['request-fairness-antecedent','response-fairness-antecedent']
FORMAL_NAMES=['isa','protocol','progress','covers','bad-add','bad-branch','bad-edge']
PLAN=[('positive-fast','core',['+DELAY=0'],None),('positive-delayed','core',['+DELAY=3'],None),('negative-alu-observer','core',['+CORRUPT_ALU'],'CPU01_B3_RETIRE'),('negative-branch-observer','core',['+CORRUPT_BRANCH'],'CPU01_B3_RETIRE'),('negative-rtl-add','bad-add',[],'CPU01_B3_RETIRE'),('negative-rtl-branch','bad-branch',[],'CPU01_B3_RETIRE'),('repair','core',['+DELAY=0'],None)]

def mutation(name):
    if name=='bad-add':file='rv32i_alu';old='result_o = lhs_i + rhs_i;';new='result_o = lhs_i ^ rhs_i;'
    elif name=='bad-branch':file='cpu01_core';old='branch_taken = $signed(rs1) < $signed(rs2);';new='branch_taken = rs1 < rs2;'
    elif name=='bad-edge':file='cpu01_core';old='else if (mem_req_ready_i) state_q <= FETCH_RSP;';new='else if (mem_req_ready_i) state_q <= DATA_RSP;'
    else:raise ValueError('unknown mutation')
    s=(STAGE/f'rtl/{file}.sv').read_text()
    if s.count(old)!=1:raise ValueError('production mutation anchor changed')
    return s.replace(old,new)

def qualify(text):
    p=(STAGE/'rtl/cpu01_pkg.sv').read_text();symbols=re.findall(r'} (\w+);',p)+re.findall(r'localparam logic \[31:0\] (\w+)',p)
    for enums in re.findall(r'typedef enum logic \[3:0\] {([^}]+)}',p):symbols+=re.findall(r'\w+',enums)
    text=text.replace('  import cpu01_pkg::*;','')
    for s in symbols:text=re.sub(r'(?<!::)\b'+s+r'\b','cpu01_pkg::'+s,text)
    return text

def formal_source(name):
    module='rv32i_alu' if name=='bad-add' else 'cpu01_core' if name in ['bad-branch','bad-edge'] else name
    raw=mutation(name) if name.startswith('bad-') else (STAGE/f'rtl/{module}.sv').read_text()
    s=qualify(raw)
    if module=='cpu01_core':
        if s.count('retire_o\n);')!=1 or s.count('endmodule')!=1:raise ValueError('observer injection anchor changed')
        s=s.replace('retire_o\n);','retire_o,\n  output logic [3:0] proof_bad, output logic [31:0] proof_witness\n);').replace('endmodule',(HERE/'observer.sv.inc').read_text()+'\nendmodule')
    return s

def files(mode):
    f=[E.rel(STAGE/p) for p in (STAGE/'rtl.f').read_text().splitlines()]
    if mode!='core':
        old='rv32i_alu.sv' if mode=='bad-add' else 'cpu01_core.sv'
        f=[E.rel(HERE/(mode+'.sv')) if p.endswith('/'+old) else p for p in f]
    return f+[E.rel(HERE/'contract_tb.sv')]

def formal_inputs(name):
    a='bad-add' if name=='bad-add' else 'rv32i_alu';c=name if name in ['bad-branch','bad-edge'] else 'cpu01_core'
    return [E.rel(STAGE/'rtl/cpu01_pkg.sv'),E.rel(HERE/(a+'-formal.sv')),E.rel(HERE/'rv32i_decode-formal.sv'),E.rel(HERE/(c+'-formal.sv'))]

def formal_script(name):
    fair=name in ['progress','covers'];s='read_verilog -formal -sv '+('-DBOUNDED_FAIRNESS ' if fair else '')+' '.join(formal_inputs(name))+';\n'
    s+='prep -top cpu01_core -flatten; async2sync; dffunmap; opt;\n'
    if name=='covers':
        reset=' -set-at 1 rst_ni 0'+''.join(f' -set-at {i} rst_ni 1' for i in range(2,9))
        for i in range(32):s+=f'sat -seq 8 -set-init-zero -set-assumes{reset} -set-at 8 proof_witness[{i}] 1 -show proof_witness;\n'
    elif name.startswith('bad-'):
        bit='2' if name=='bad-edge' else '1:0'
        s+=f'sat -seq 8 -set-init-zero -set-at 1 rst_ni 0 -prove proof_bad[{bit}] 0 -show proof_bad -show proof_witness -falsify;\n'
    else:
        bit={'isa':'1:0','protocol':'2','progress':'3:2'}[name]
        s+='sat -seq 2 -tempinduct -maxsteps '+('8' if name=='isa' else '4')+' -set-init-zero -set-at 1 rst_ni 0 '+('-set-assumes ' if fair else '')+f'-prove proof_bad[{bit}] 0 -show proof_bad -verify;\n'
    return s

def generated():
    d={name+'.sv':mutation(name) for name in ['bad-add','bad-branch','bad-edge']}
    d.update({name+'-formal.sv':formal_source(name) for name in ['rv32i_alu','rv32i_decode','cpu01_core','bad-add','bad-branch','bad-edge']})
    d.update({'proof-'+name+'.ys':formal_script(name) for name in FORMAL_NAMES});return d

def sources():
    p={ROOT/'tools/early3-evidence.py',STAGE/'rtl.f',STAGE/'verification.md',STAGE/'verification/contract.md'}
    p.update(HERE/n for n in ['run.py','test_archive.py','README.md','contract_tb.sv','observer.sv.inc',*generated()])
    for mode in ['core','bad-add','bad-branch']:p.update(ROOT/x for x in files(mode))
    return {E.rel(x):E.sha(x) for x in sorted(p)}

def inventory():
    c={}
    for immediate in range(2):
        for op in range(10):
            if immediate and op==1:continue
            for a,b,z in itertools.product(range(12),range(8 if immediate else 12),range(2)):
                c[f'matrix=alu immediate={immediate} op={op} a={a} b={b} zero={z}']=1
    for k,a,b,back,align in itertools.product(range(6),range(12),range(12),range(2),range(2)):
        av,bv=VALUES[a],VALUES[b];sa=av-(1<<32) if av>>31 else av;sb=bv-(1<<32) if bv>>31 else bv
        taken=[av==bv,av!=bv,sa<sb,sa>=sb,av<bv,av>=bv][k];disagree=(sa<sb)!=(av<bv)
        c[f'matrix=branch kind={k} a={a} b={b} backwards={back} alignment={align} taken={int(taken)} disagreement={int(disagree)}']=1
    for k,a,r in itertools.product(range(3),[0,1,3,31],[0,1,3,31]):c[f'matrix=channel kind={k} accept={a} response={r}']=1
    return c

def parse(text,delay,code=0):
    E.positive(text,code);cells={}
    for l in text.splitlines():
        if not l.startswith('CPU01_B3_CELL '):continue
        m=re.fullmatch(r'CPU01_B3_CELL (.+) hits=1',l)
        if not m or m[1] in cells:raise ValueError('bad/duplicate CPU1 cell')
        cells[m[1]]=1
    if cells!=inventory() or re.findall(r'^CPU01_B3_PASS cells=(\d+) compared=(\d+) data=(\d+) faults=(\d+) delay=(\d+)$',text,re.M)!=[('8112','40560','32','864',str(delay))]:raise ValueError('incomplete CPU1 products')
    return cells

def formal_outcome(name,text,code=0):
    if code!=0 or re.search(r'\bERROR:|%Error:|Traceback|Fatal error',text):raise ValueError('failed formal worker')
    if len(re.findall(r'^PYOSYS Yosys 0\.71\+40 .*$',text,re.M))!=1:raise ValueError('missing pinned formal tool identity')
    success=text.count('Induction step proven: SUCCESS!');sat=text.count('SAT solving finished - model found:');failure=text.count('SAT proof finished - model found: FAIL!')
    if name=='covers':
        if (success,sat,failure)!=(0,32,0) or 'no model found' in text:raise ValueError('missing nonvacuity models')
        for i in range(32):
            if len(re.findall(r'Import set-constraint for this timestep: \\proof_witness \['+str(i)+r'\] = 1\x271',text))!=1:raise ValueError('wrong nonvacuity target')
    elif name.startswith('bad-'):
        if (success,sat,failure)!=(0,0,1):raise ValueError('RTL mutation did not produce counterexample')
    elif (success,sat,failure)!=(1,0,0):raise ValueError('missing induction result')

def formal_run(name,pythonpath):
    script=HERE/('proof-'+name+'.ys');path=HERE/('proof-'+name+'.log');cmd=[sys.executable,E.rel(HERE/'run.py'),'formal-worker','--script',E.rel(script)]
    env=dict(os.environ,PYTHONPATH=str(Path(pythonpath).resolve()));inputs={p:E.sha(ROOT/p) for p in formal_inputs(name)+[E.rel(script),E.rel(HERE/'run.py'),E.rel(HERE/'observer.sv.inc')]}
    code=E.logged(cmd,path,'FORMAL_INPUTS '+json.dumps(inputs,sort_keys=True)+'\nENV '+json.dumps({'PYTHONPATH':env['PYTHONPATH']},sort_keys=True)+'\n',env=env,timeout=600)
    r=dict(name=name,command=cmd,cwd=str(ROOT),environment={'PYTHONPATH':env['PYTHONPATH']},inputs_sha256=inputs,exit_code=code,log=E.rel(path),log_sha256=E.sha(path));r['fingerprint']=E.fingerprint(r)
    formal_outcome(name,path.read_text(),code);return r

def validate_formal(r,name):
    script=HERE/('proof-'+name+'.ys');inputs={p:E.sha(ROOT/p) for p in formal_inputs(name)+[E.rel(script),E.rel(HERE/'run.py'),E.rel(HERE/'observer.sv.inc')]}
    expected=[r['command'][0],E.rel(HERE/'run.py'),'formal-worker','--script',E.rel(script)]
    if r['name']!=name or r['command']!=expected or Path(r['command'][0]).name not in ['python3','python'] or not Path(r['cwd']).is_absolute() or set(r['environment'])!={'PYTHONPATH'} or not Path(r['environment']['PYTHONPATH']).is_absolute() or r['inputs_sha256']!=inputs or r['log']!=E.rel(HERE/('proof-'+name+'.log')):raise ValueError('wrong formal provenance')
    if E.fingerprint({k:v for k,v in r.items() if k!='fingerprint'})!=r['fingerprint']:raise ValueError('damaged formal receipt')
    path=ROOT/r['log'];text=path.read_text()
    header='COMMAND '+json.dumps(r['command'])+'\nFORMAL_INPUTS '+json.dumps(inputs,sort_keys=True)+'\nENV '+json.dumps(r['environment'],sort_keys=True)+'\n'
    if E.sha(path)!=r['log_sha256'] or not text.startswith(header):raise ValueError('stale formal log')
    formal_outcome(name,text,r['exit_code'])

def reduce(r):
    if [b['name'] for b in r['builds']]!=['core','bad-add','bad-branch'] or len(r['runs'])!=len(PLAN) or [f['name'] for f in r['formal']]!=FORMAL_NAMES:raise ValueError('wrong exact execution inventory')
    builds={b['name']:b for b in r['builds']};cells=Counter()
    for b in builds.values():E.validate_build(b,1,b['name'],files(b['name']),TOP,FLAGS)
    for run,(name,mode,args,negative) in zip(r['runs'],PLAN):
        text=E.validate_run(run,builds[mode],1,name,args)
        if negative:E.negative(text,run['exit_code'],negative)
        else:cells.update(parse(text,3 if name=='positive-delayed' else 0,run['exit_code']))
    for f,name in zip(r['formal'],FORMAL_NAMES):validate_formal(f,name)
    for n in ['isa','protocol','progress']:cells['formal=induction-'+n]=1
    for n in WITNESSES:cells['formal=cover-'+n]=1
    for n in ['bad-add','bad-branch','bad-edge']:cells['formal=counterexample-'+n]=1
    return dict(sorted(cells.items()))

def check(record=None):
    r=json.loads(RESULT.read_text()) if record is None else record
    if r.get('status')!='pass' or r.get('cpu')!=1 or r.get('base_revision')!=BASE or r['source_hashes']!=sources() or any((HERE/n).read_text()!=t for n,t in generated().items()):raise ValueError('stale CPU1 source/derived proof')
    if r['requirements']!=TARGETS or r['defined']!=8150 or r['unhit']!=[] or r['cells']!=reduce(r):raise ValueError('CPU1 report disagrees with raw evidence')
    print('PASS CPU01 backlog3: 8112 measured cells per schedule; ISA/protocol/progress induction, 32 nonvacuity witnesses, 3 formal RTL counterexamples and repaired simulation replay');return r

def publish(r):
    p=STAGE/'verification/requirements.json';d=json.loads(p.read_text());path=E.rel(RESULT)
    for row in d['requirements']:
        if row['id'] not in TARGETS:continue
        ident=row['id'];keys=sorted(k for k in r['cells'] if (ident=='CPU01-V001' and ('matrix=alu' in k or 'isa' in k or 'alu-' in k)) or (ident=='CPU01-V003' and ('matrix=branch' in k or 'isa' in k or 'branch' in k)) or (ident=='CPU01-V009' and ('matrix=channel' in k or k.startswith('formal='))) or ident in ['CPU01-G005','CPU01-G008'])
        detail='Full-core finite ALU/branch/independent-handshake products checked against bit-vector retirement/GPR oracle; inductive x0 and successful ALU destination/branch next-PC proof; inductive request ownership, explicit legal controller transitions, held payload and no duplicate retirement; progress induction under explicit four-opportunity endpoint fairness; 32 reachable antecedent/edge witnesses; independent observer controls, two real RTL simulation failures, three formal RTL counterexamples and repaired baseline replay. No physical implementation or unrestricted environmental liveness is asserted.'
        row.update(status='checked',open=[],evidence=[dict(kind='coverage',path=path,detail=detail)],interaction_evidence=[dict(interaction=i,path=path,required_cells=keys,hit_cells=keys) for i in row['required_interactions']])
    p.write_text(json.dumps(d,indent=2)+'\n')

def run(tool,pythonpath):
    for name,text in generated().items():(HERE/name).write_text(text)
    bound=sources();builds=[E.build(1,n,tool,files(n),TOP,FLAGS) for n in ['core','bad-add','bad-branch']];mapping={b['name']:b for b in builds}
    runs=[E.run(1,n,mapping[b],a) for n,b,a,_ in PLAN]
    for r,(name,_,_,negative) in zip(runs,PLAN):
        text=(ROOT/r['log']).read_text()
        if negative:E.negative(text,r['exit_code'],negative)
        else:parse(text,3 if name=='positive-delayed' else 0,r['exit_code'])
    formal=[formal_run(n,pythonpath) for n in FORMAL_NAMES]
    r=dict(schema_version=1,cpu=1,status='pass',base_revision=BASE,source_hashes=bound,requirements=TARGETS,builds=builds,runs=runs,formal=formal,defined=8150,unhit=[],scope='Reset PC zero; actual full CPU1 source with a verification-only observer; unbounded safety induction, bounded-fair progress induction, finite nonvacuity; not a whole-stage physical or whole-ISA formal certification.')
    r['cells']=reduce(r)
    if sources()!=bound:raise ValueError('CPU1 sources changed during execution')
    RESULT.write_text(json.dumps(r,indent=2,sort_keys=True)+'\n');publish(check())
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('mode',choices=['run','check','formal-worker']);p.add_argument('--verilator',default='verilator');p.add_argument('--yosys-pythonpath',default=os.environ.get('PYTHONPATH',''));p.add_argument('--script');a=p.parse_args()
    if a.mode=='formal-worker':
        from pyosys import libyosys as ys
        print('PYOSYS '+ys.yosys_maybe_version(),flush=True);ys.run_pass((ROOT/a.script).read_text())
    elif a.mode=='run':run(a.verilator,a.yosys_pythonpath)
    else:check()
