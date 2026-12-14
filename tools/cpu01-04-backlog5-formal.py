#!/usr/bin/env python3
"""Actual-source reduced formal targets for the final CPU1--4 obligations.

read_slang preserves the production SystemVerilog types and expressions. The
only derived-source change is read-only observer ports and the appended monitor;
isolated mutation variants are explicitly named and are required to fail.
"""
from __future__ import annotations
import argparse,copy,hashlib,json,os,re,subprocess,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
SELF=Path(__file__).resolve()
BASE='6b68a6361edf2c9122401f149e591aa8a2ee30f5'
CONFIGS={
 'pipeline':dict(cpu=2,module='cpu02_core',observer='core-observer.sv.inc',files=['cpu01_pkg.sv','cpu02_pkg.sv','rv32i_alu.sv','rv32i_decode.sv'],params='',safe='5:0',progress='6',covers=14,depth=16),
 'cache':dict(cpu=3,module='cpu03_cache',observer='cache-observer.sv.inc',files=['cpu02_pkg.sv','cpu03_pkg.sv'],params='-G LINES=2',safe='4:0',progress='5',covers=15,depth=32),
 'csr':dict(cpu=4,module='cpu04_csr',observer='csr-observer.sv.inc',files=['cpu04_pkg.sv'],params='',safe='4:0',covers=12,depth=8),
 'pmp':dict(cpu=4,module='cpu04_pmp',observer='pmp-observer.sv.inc',files=['cpu04_pkg.sv'],params='',safe='0',covers=11,depth=1,combinational=True),
 'fabric':dict(cpu=4,module='cpu04_fabric',observer='fabric-observer.sv.inc',files=['cpu04_pkg.sv'],params='',safe='4:0',progress='5',covers=12,depth=14),
 'boundary':dict(cpu=4,module='cpu04_core',observer='boundary-observer.sv.inc',files=['cpu01_pkg.sv','cpu02_pkg.sv','cpu03_pkg.sv','cpu04_pkg.sv','rv32i_alu.sv','rv32i_decode.sv','rv32c_decode.sv','rv32m_iterative.sv','cpu04_csr.sv','cpu04_pmp.sv','cpu03_pipeline.sv','cpu03_cache.sv','cpu03_system.sv'],params='',safe='1:0',covers=6,depth=24),
}
CUTPOINTS={
 # These contracts quantify over *arbitrary* operand/numerical results. The
 # proof does not assume an ALU result, branch decision or loaded value correct;
 # inherited independent ISA suites remain the numerical correctness evidence.
 'pipeline':['id_rs1','id_rs2','alu_result','branch_taken','load_result'],
 # Component composition: PMP is proved independently. Allow decisions and
 # pipeline request operands may be adversarial here, making admission/owner
 # gating a stronger property than one restricted to one instruction program.
 'boundary':['ifetch_allow','data_allow','iline_allow','dline_allow',
   'engine.p_ireq_valid','engine.p_ireq_addr','engine.p_irsp_ready',
   'engine.p_dreq_valid','engine.p_dreq_addr','engine.p_dreq_write','engine.p_dreq_wdata','engine.p_dreq_wstrb','engine.p_dreq_size','engine.p_drsp_ready',
   'engine.p_maint_valid','engine.p_maint_rsp_ready'],
}
SAFETY={
 'pipeline':[(5,'ownership',[]),(3,'fault-kill',[]),(0,'forward-priority',[]),(1,'stall-preservation',[]),(2,'stable-requests',[3,5]),(4,'retirement-conservation',[3,5])],
 'cache':[(0,'tags-owner',[]),(2,'refill-completeness',[]),(3,'dirty-victim',[]),(4,'bus-ownership',[]),(1,'byte-conservation',[0,2])],
 'csr':[(None,'locks-traps-irqs',[])],
 'pmp':[(0,'interval-equivalence',[])],
 'fabric':[(None,'ownership-arbitration',[])],
 'boundary':[(None,'permission-admission',[])],
}
COVERS={
 'pipeline':[(0,'reset-exit',3),(1,'held-fetch',4),(2,'held-data',12),(3,'mem-over-wb',16),(4,'blocked-load-over-wb',16),(5,'wb-operand2',16),(6,'kill-versus-stall',12),(7,'fault-with-younger',14),(8,'redirect',12),(9,'terminal-trap',14),(10,'pipeline-backpressure',16),(11,'request-fairness-premise',14),(12,'response-fairness-premise',15),(13,'successful-retirement',12)],
 'cache':[(0,'reset-exit',2),(1,'cache-hit',15),(2,'cache-miss',3),(3,'complete-install',11),(4,'refill-error',6),(5,'dirty-writeback-error',18),(6,'dirty-writeback',16),(7,'partial-byte-hit',15),(8,'maintenance-scan',3),(9,'maintenance-response',5),(10,'uncached-owner',5),(11,'request-fairness-premise',7),(12,'response-fairness-premise',8),(13,'held-response',7),(14,'second-line-maintenance',18)],
 'csr':[(0,'reset-exit',3),(1,'locked-config-write',6),(2,'locked-tor-predecessor',6),(3,'user-trap',7),(4,'machine-trap',4),(5,'return-to-user',5),(6,'return-to-machine',6),(7,'external-interrupt',5),(8,'software-interrupt',5),(9,'timer-interrupt',5),(10,'interrupt-trap-state',4),(11,'illegal-write',4)],
 'pmp':[(i,n,1) for i,n in enumerate(['unmatched-user-denied','unmatched-machine-allowed','partial-match-denied','locked-machine-denied','first-entry-wins','last-entry-match','tor','na4','napot','address-wrap-denied','zero-size-denied'])],
 'fabric':[(0,'reset-exit',3),(1,'instruction-master',4),(2,'data-master',4),(3,'dma-shared',4),(4,'dma-denied',5),(5,'held-memory-request',5),(6,'held-mmio-request',5),(7,'request-fairness-premise',7),(8,'response-fairness-premise',8),(9,'instruction-after-two',10),(10,'data-after-two',10),(11,'dma-after-two',10)],
 'boundary':[(0,'instruction-admitted',5),(1,'data-admitted',3),(2,'instruction-denied',5),(3,'data-denied',3),(4,'instruction-line-refill',8),(5,'data-line-refill',6)],
}
NEGATIVES={
 'pipeline':[('bad-forward',0,14),('bad-kill',3,14)],
 'cache':[('bad-install',2,12),('bad-mask',1,18)],
 'csr':[('bad-lock',0,6)],'pmp':[('bad-lock',0,1)],
 'fabric':[('bad-firewall',1,4)],'boundary':[('bad-admission',0,4)],
}
def plan(cpu):
 rows=[]
 for target,c in CONFIGS.items():
  if c['cpu']!=cpu:continue
  for bit,name,lemmas in SAFETY[target]:rows.append(dict(name='prove-'+name,target=target,variant='base',mode='safety',bit=bit,steps=8,lemmas=lemmas))
  if 'progress' in c:rows.append(dict(name='prove-progress',target=target,variant='base',mode='progress',bit=None,steps=8,lemmas=[3,5] if target=='pipeline' else []))
  for bit,name,depth in COVERS[target]:rows.append(dict(name='cover-'+name,target=target,variant='base',mode='cover',bit=bit,steps=depth,lemmas=[]))
  for variant,bit,depth in NEGATIVES[target]:rows.append(dict(name='negative-'+variant,target=target,variant=variant,mode='negative',bit=bit,steps=depth,lemmas=[]))
  bit,name,lemmas=SAFETY[target][-1]
  rows.append(dict(name='repaired-'+name,target=target,variant='base',mode='safety',bit=bit,steps=8,lemmas=lemmas))
 return rows
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def rel(p):return str(Path(p).relative_to(ROOT))
def directory(target):return ROOT/f"cores/cpu{CONFIGS[target]['cpu']:02d}/verification/backlog5"
def mutation(target,name,source):
 if name=='base':return source
 mutations={
  ('pipeline','bad-forward'):('if (mem_forwardable) begin','if (mem_forwardable && !wb_forwardable) begin'),
  ('pipeline','bad-kill'):('if (flush_front) begin\n        if_q.valid','if (flush_front && !load_use_stall) begin\n        if_q.valid'),
  ('cache','bad-install'):("if (beat_q == 2'd3) begin\n              data_q", "if (beat_q == 2'd2) begin\n              data_q"),
  ('cache','bad-mask'):('if (owner_wstrb_q[b]) data_q',"if (1'b1) data_q"),
  ('csr','bad-lock'):('&& !state_q.pmpcfg[entry][7]',"&& 1'b1"),
  ('pmp','bad-lock'):('(privilege_i == PRIV_M && !cfg_i[entry][7])','(privilege_i == PRIV_M)'),
  ('fabric','bad-firewall'):('(owner_q != 2 || in_shared(request_q.addr))',"1'b1"),
 }
 if target=='boundary' and name=='bad-admission':return source
 old,new=mutations[(target,name)]
 count=source.count(old)
 if count!=(2 if name=='bad-forward' or (target=='csr' and name=='bad-lock') else 1):raise ValueError('Mutation anchor changed: '+name)
 return source.replace(old,new)
def generated_source(target,variant='base'):
 c=CONFIGS[target];d=directory(target)
 s=mutation(target,variant,(ROOT/f"cores/cpu{c['cpu']:02d}/rtl/{c['module']}.sv").read_text())
 if target=='boundary':
  old="cpu03_system #(.RESET_PC(RESET_PC), .ENABLE_PRIV(1'b1)) engine"
  if s.count(old)!=1:raise ValueError('Reduced cache parameter anchor changed')
  s=s.replace(old,"cpu03_system #(.RESET_PC(RESET_PC), .ENABLE_PRIV(1'b1), .ICACHE_LINES(2), .DCACHE_LINES(2)) engine")
 if s.count('\n);')!=1 or s.count('endmodule')!=1:raise ValueError('Observer insertion anchor changed')
 s=s.replace('\n);',',\n  output logic [31:0] proof_bad,\n  output logic [31:0] proof_witness\n);')
 return s.replace('endmodule',(d/c['observer']).read_text()+'\nendmodule')
def source_file(target,variant):return directory(target)/(target+'-'+variant+'.sv')
def source_files(target,variant):
 c=CONFIGS[target];p=ROOT/f"cores/cpu{c['cpu']:02d}/rtl"
 return [rel(directory(target)/'pmp-package.sv') if target=='pmp' and f=='cpu04_pkg.sv'
   else rel(directory(target)/'boundary-bad-admission-system.sv') if target=='boundary' and variant=='bad-admission' and f=='cpu03_system.sv'
   else rel(p/f) for f in c['files']]+[rel(source_file(target,variant))]
def pmp_package():
 s=(ROOT/'cores/cpu04/rtl/cpu04_pkg.sv').read_text();old='localparam int PMP_ENTRIES = 16;'
 if s.count(old)!=1:raise ValueError('PMP reduction anchor changed')
 return s.replace(old,'localparam int PMP_ENTRIES = 2; // Reduced formal priority/overlap configuration.')
def generate(target,variant):
 p=source_file(target,variant);p.parent.mkdir(parents=True,exist_ok=True);p.write_text(generated_source(target,variant))
 if target=='pmp':(directory(target)/'pmp-package.sv').write_text(pmp_package())
 if target=='boundary' and variant=='bad-admission':(directory(target)/'boundary-bad-admission-system.sv').write_text(boundary_mutant())
def boundary_mutant():
 s=(ROOT/'cores/cpu04/rtl/cpu03_system.sv').read_text()
 old='.req_valid_i(p_dreq_valid && data_access_i.allow && !denied_data_q)'
 if s.count(old)!=1:raise ValueError('Admission mutation anchor changed')
 return s.replace(old,'.req_valid_i(p_dreq_valid && !denied_data_q)')
def worker(target,variant,action,bit=None,steps=None,lemmas=()):
 from pyosys import libyosys as ys
 c=CONFIGS[target];print('FORMAL_TOOL '+ys.yosys_maybe_version(),flush=True)
 inputs=source_files(target,variant)
 command='read_slang -D SYNTHESIS '+('-D BOUNDED_FAIRNESS ' if action=='progress' else '')+'--top '+c['module']+' '+c['params']+' '+' '.join(inputs)
 print('FRONTEND '+command,flush=True)
 design=ys.Design();ys.run_pass(command,design)
 top=design.top_module()
 print('FORMAL_INPUT_PORTS '+json.dumps({str(w.name):w.width for w in top.wires_.values() if w.port_input},sort_keys=True),flush=True)
 cuts=CUTPOINTS.get(target,[])
 for name in cuts:
  if top.wire('\\'+name) is None:raise ValueError('Missing formal cutpoint '+name)
 if cuts:ys.run_pass('cutpoint '+' '.join('w:'+name for name in cuts),design)
 if cuts:
  count=sum(str(c.type)=='$anyseq' for c in top.cells_.values())
  if count!=len(cuts):raise ValueError(f'Missing symbolic cutpoint cells: {count} != {len(cuts)}')
  print('FORMAL_SYMBOLIC_CUTPOINT_CELLS '+str(count),flush=True)
 print('FORMAL_OVERAPPROXIMATION '+json.dumps(cuts),flush=True)
 # Drop unobserved public outputs, not their logic; cone removal after this
 # is ordinary synthesis optimization. No production state/input is forced.
 for w in top.wires_.values():
  if w.port_output:
   w.port_output=False;w.port_id=0
 field=str(bit) if bit is not None else c['progress'] if action=='progress' else c['safe']
 nums=[int(x) for x in field.split(':')];low=min(nums);width=max(nums)-low+1
 observed=top.wire('\\proof_witness' if action=='cover' else '\\proof_bad')
 query=top.addWire('\\formal_query',width);query.port_output=True;query.port_id=len(top.ports)+1
 top.connect(ys.SigSpec(query),ys.SigSpec(observed,low,width))
 if lemmas:
  guards=top.addWire('\\formal_lemmas',len(lemmas));guards.port_output=True;guards.port_id=len(top.ports)+2
  for n,index in enumerate(lemmas):top.connect(ys.SigSpec(guards,n,1),ys.SigSpec(top.wire('\\proof_bad'),index,1))
 top.fixup_ports()
 ys.run_pass('prep -top '+c['module']+'; async2sync; dffunmap; memory_map; opt_clean; opt',design)
 if c.get('combinational'):
  command='sat -set-assumes '+(f'-set formal_query 1 -show formal_query' if action=='cover' else '-prove formal_query 0 -show formal_query '+('-falsify' if action=='negative' else '-verify'))+' -timeout 300'
 elif action=='cover':
  n=steps or c['depth'];reset=' -set-at 1 rst_ni 0'+''.join(f' -set-at {i} rst_ni 1' for i in range(2,n+1))
  command=f'sat -seq {n} {reset} -set-at {n} formal_query 1 -show formal_query -timeout 300'
 elif action=='negative':
  command=f"sat -seq {steps or c['depth']} -set-at 1 rst_ni 0 -prove formal_query 0 -show formal_query -falsify -timeout 300"
 else:
  command=f"sat -seq 2 -tempinduct -maxsteps {steps or 12} -set-at 1 rst_ni 0 "+('-set-assumes ' if action=='progress' else '')+'-prove formal_query 0 -show formal_query -verify -timeout 300'
 if lemmas:command+=' -set formal_lemmas 0'
 print('FORMAL_PROPERTY '+field,flush=True);print('FORMAL_LEMMAS '+json.dumps(list(lemmas)),flush=True);print('FORMAL_QUERY '+command,flush=True);ys.run_pass(command,design)
 print('FORMAL_COMPLETED '+json.dumps(dict(target=target,variant=variant,mode=action,field=field,lemmas=list(lemmas)),sort_keys=True),flush=True)
def target_sources(target):
 c=CONFIGS[target];d=directory(target);p=ROOT/f"cores/cpu{c['cpu']:02d}/rtl"
 files={SELF,d/c['observer'],p/(c['module']+'.sv')}
 files.update(p/f for f in c['files'])
 for variant in ['base',*[x[0] for x in NEGATIVES[target]]]:
  files.update(ROOT/f for f in source_files(target,variant))
 return {rel(p):sha(p) for p in sorted(files)}
def sources(cpu):
 result={}
 for target,c in CONFIGS.items():
  if c['cpu']==cpu:result.update(target_sources(target))
 return dict(sorted(result.items()))
def command(item,executable):
 cmd=[executable,rel(SELF),'worker','--target',item['target'],'--variant',item['variant'],'--mode',item['mode'],'--steps',str(item['steps'])]
 if item['bit'] is not None:cmd+=['--bit',str(item['bit'])]
 if item['lemmas']:cmd+=['--lemmas',','.join(map(str,item['lemmas']))]
 return cmd
def logfile(item):return directory(item['target'])/'formal'/item['target']/(item['name']+'.log')
def field(item):return str(item['bit']) if item['bit'] is not None else CONFIGS[item['target']]['progress' if item['mode']=='progress' else 'safe']
def outcome(text,item,code):
 if code!=0 or re.search(r'^ERROR:|Traceback \(most recent call last\)|^%Error',text,re.M):raise ValueError('Unsuccessful formal process: '+item['name'])
 if len(re.findall(r'^FORMAL_TOOL Yosys 0\.71\+40 .+$',text,re.M))!=1:raise ValueError('Missing pinned native tool version')
 expected=dict(target=item['target'],variant=item['variant'],mode=item['mode'],field=field(item),lemmas=item['lemmas'])
 if text.count('FORMAL_COMPLETED '+json.dumps(expected,sort_keys=True)+'\n')!=1:raise ValueError('Incomplete/misidentified formal execution')
 if re.findall(r'^FORMAL_PROPERTY (.+)$',text,re.M)!=[field(item)] or re.findall(r'^FORMAL_LEMMAS (.+)$',text,re.M)!=[json.dumps(item['lemmas'])]:raise ValueError('Different theorem or lemma set')
 cuts=CUTPOINTS.get(item['target'],[])
 if re.findall(r'^FORMAL_OVERAPPROXIMATION (.+)$',text,re.M)!=[json.dumps(cuts)]:raise ValueError('Different abstraction boundary')
 if cuts and re.findall(r'^FORMAL_SYMBOLIC_CUTPOINT_CELLS (\d+)$',text,re.M)!=[str(len(cuts))]:raise ValueError('Undriven symbolic stimulus')
 ports=re.findall(r'^FORMAL_INPUT_PORTS (.+)$',text,re.M)
 if len(ports)!=1:raise ValueError('Missing symbolic top input inventory')
 ports=json.loads(ports[0])
 if CONFIGS[item['target']].get('combinational'):
  if ports.get('\\cfg_i')!=16 or ports.get('\\addr_i')!=64:raise ValueError('Wrong reduced PMP input configuration')
 elif ports.get('\\clk_i')!=1 or ports.get('\\rst_ni')!=1:raise ValueError('Missing clock/reset input ports')
 induction=text.count('Induction step proven: SUCCESS!');sat=text.count('SAT solving finished - model found:');negative=text.count('SAT proof finished - model found: FAIL!');combinational=text.count('SAT proof finished - no model found: SUCCESS!')
 expected_counts=(0,1,0,0) if item['mode']=='cover' else (0,0,1,0) if item['mode']=='negative' else (0,0,0,1) if CONFIGS[item['target']].get('combinational') else (1,0,0,0)
 if (induction,sat,negative,combinational)!=expected_counts:raise ValueError('Wrong proof/reachability/counterexample result: '+item['name'])
 return ports
def verify_derived(cpu):
 for target,c in CONFIGS.items():
  if c['cpu']!=cpu:continue
  for variant in ['base',*[x[0] for x in NEGATIVES[target]]]:
   if source_file(target,variant).read_text()!=generated_source(target,variant):raise ValueError('Derived source differs from production and observer: '+target+'/'+variant)
  if target=='pmp' and (directory(target)/'pmp-package.sv').read_text()!=pmp_package():raise ValueError('Changed reduced PMP package')
  if target=='boundary' and (directory(target)/'boundary-bad-admission-system.sv').read_text()!=boundary_mutant():raise ValueError('Changed admission mutation')
def expected_record(cpu,runs):
 cells={f"formal/{r['target']}/{r['name']}":1 for r in plan(cpu)}
 return dict(schema_version=1,cpu=cpu,status='pass',baseline_commit=BASE,source_hashes=sources(cpu),runs=runs,cells=cells,defined=len(cells),unhit=[],
  scope='Actual-source reduced formal component/control theorems with explicit overapproximations, reset-reachable antecedent witnesses, isolated production RTL counterexamples and repaired-source proofs. Temporal induction is distinguished from finite covers/counterexamples. No physical timing or unrestricted platform/liveness claim.')
def report_path(cpu):return ROOT/f'cores/cpu{cpu:02d}/verification/backlog5/formal-results.json'
def check(cpu,record=None,quiet=False):
 verify_derived(cpu);r=json.loads(report_path(cpu).read_text()) if record is None else record
 if r!=expected_record(cpu,r.get('runs',[])):raise ValueError('Changed formal manifest or coverage')
 if len(r['runs'])!=len(plan(cpu)):raise ValueError('Incomplete formal plan')
 proved=set()
 for item,run in zip(plan(cpu),r['runs']):
  cmd=command(item,run['command'][0]);p=logfile(item);bound=target_sources(item['target'])
  if Path(run['command'][0]).name not in ('python','python3') or run['command']!=cmd or run['plan']!=item or run['source_hashes']!=bound or run['log']!=rel(p) or run['log_sha256']!=sha(p) or not Path(run['cwd']).is_absolute() or set(run['environment'])!={'PYTHONPATH'} or not Path(run['environment']['PYTHONPATH']).is_absolute():raise ValueError('Changed formal command or provenance')
  header='COMMAND '+json.dumps(cmd)+'\nSOURCE_HASHES '+json.dumps(bound,sort_keys=True)+'\nENV '+json.dumps(run['environment'],sort_keys=True)+'\n'
  text=p.read_text()
  if not text.startswith(header):raise ValueError('Missing raw provenance header')
  if outcome(text,item,run['exit_code'])!=run['input_ports']:raise ValueError('Changed symbolic source inventory')
  for lemma in item['lemmas']:
   if (item['target'],lemma) not in proved:raise ValueError('Unproved lemma used as an assumption')
  if item['mode']=='safety' and item['variant']=='base':
   nums=[int(n) for n in field(item).split(':')]
   proved.update((item['target'],n) for n in range(min(nums),max(nums)+1))
 if not quiet:print(f'PASS CPU{cpu:02d} reduced formal: {len(r["runs"])} exact proofs/covers/counterexamples/repairs, source adapters and lemma dependencies verified')
 return r
def run(cpu,pythonpath):
 for target,c in CONFIGS.items():
  if c['cpu']==cpu:
   for variant in ['base',*[x[0] for x in NEGATIVES[target]]]:generate(target,variant)
 before=sources(cpu);runs=[]
 for item in plan(cpu):
  p=logfile(item);p.parent.mkdir(parents=True,exist_ok=True);cmd=command(item,sys.executable);bound=target_sources(item['target']);env={'PYTHONPATH':str(Path(pythonpath).resolve())}
  with p.open('w') as f:
   f.write('COMMAND '+json.dumps(cmd)+'\nSOURCE_HASHES '+json.dumps(bound,sort_keys=True)+'\nENV '+json.dumps(env,sort_keys=True)+'\n');f.flush()
   result=subprocess.run(cmd,cwd=ROOT,env=dict(os.environ,**env),stdout=f,stderr=subprocess.STDOUT,timeout=600)
  ports=outcome(p.read_text(),item,result.returncode)
  runs.append(dict(plan=item,command=cmd,cwd=str(ROOT),environment=env,source_hashes=bound,exit_code=result.returncode,log=rel(p),log_sha256=sha(p),input_ports=ports))
  print(f"PASS CPU{cpu:02d} {item['target']}/{item['name']}",flush=True)
 if sources(cpu)!=before:raise ValueError('Formal inputs changed during execution')
 r=expected_record(cpu,runs);report_path(cpu).write_text(json.dumps(r,indent=2,sort_keys=True)+'\n');check(cpu)
def self_test(cpu):
 r=check(cpu,quiet=True);variants=[]
 for key,value in [('status','open'),('baseline_commit','incorrect'),('defined',0),('unhit',['missing']),('cells',{}),('runs',r['runs'][:-1])]:
  x=copy.deepcopy(r);x[key]=value;variants.append(x)
 for key,value in [('exit_code',1),('log_sha256','wrong'),('input_ports',{}),('source_hashes',{}),('command',['python','unrelated.py'])]:
  x=copy.deepcopy(r);x['runs'][0][key]=value;variants.append(x)
 for x in variants:
  try:check(cpu,x,quiet=True)
  except (ValueError,KeyError,TypeError):pass
  else:raise ValueError('Damaged formal evidence accepted')
 print(f'PASS CPU{cpu:02d} formal archive controls={len(variants)}')
def main():
 p=argparse.ArgumentParser();p.add_argument('action',choices=['generate','worker','run','check','self-test']);p.add_argument('--target',choices=CONFIGS);p.add_argument('--cpu',type=int,choices=[2,3,4]);p.add_argument('--variant',default='base');p.add_argument('--mode',choices=['safety','progress','cover','negative'],default='safety');p.add_argument('--bit',type=int);p.add_argument('--steps',type=int);p.add_argument('--lemmas',default='');p.add_argument('--yosys-pythonpath',default=os.environ.get('PYTHONPATH',''));a=p.parse_args()
 if a.action in ('generate','worker') and a.target is None:p.error('--target is required for worker/generation')
 if a.action in ('run','check','self-test') and a.cpu is None:p.error('--cpu is required')
 if a.action=='generate':generate(a.target,a.variant)
 elif a.action=='worker':worker(a.target,a.variant,a.mode,a.bit,a.steps,tuple(int(n) for n in a.lemmas.split(',') if n))
 elif a.action=='run':run(a.cpu,a.yosys_pythonpath)
 elif a.action=='check':check(a.cpu)
 else:self_test(a.cpu)
if __name__=='__main__':main()
