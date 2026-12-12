"""Lift adapter send-ready fairness through the exact CPU15 external epoch guard."""
from pathlib import Path
from hashlib import sha256
import subprocess,json,re,sys
root,z3,out=map(Path,sys.argv[1:]);out.mkdir(parents=True,exist_ok=True)
core='cores/cpu15/rtl/policy_integrated/cpu15_policy_core.sv'
adapter='cores/cpu15/rtl/policy_integrated/cpu15_policy_adapter.sv'
service='cores/cpu15/rtl/policy_integrated/cpu15_policy_service.sv'
def norm(s):return re.sub(r'\s+','',re.sub(r'//[^\n]*','',s))
def exact(f,*ss):
 s=norm((root/f).read_text())
 for q in ss:
  if s.count(norm(q))!=1:raise ValueError((f,q))
exact(core,
 'cpu15_policy_warm_epoch_guard #(.MAX_TAGS(TRANSPORT_MAX_TAGS),.SLOTS(EXP_SLOTS+2)) guard(',
 '.core_req_valid_i(ra_bus_valid),.core_req_ready_o(ra_bus_ready),.core_req_i(ra_bus_request),',
 'for(int i=0;i<SLOTS;i++)begin if(live_q[i])begin live_count++; if(rsp_i.id==external_id_q[i])response_slot=i; end else if(free_slot<0)free_slot=i; end',
 'assign core_req_ready_o=local_rst_no&&state_q!=QUIET&&free_slot>=0&&!tag_exhausted_o&&!recycle_hold_q&&req_ready_i;',
 'assign req_valid_o=local_rst_no&&state_q!=QUIET&&free_slot>=0&&!tag_exhausted_o&&!recycle_hold_q&&core_req_valid_i;')
exact(adapter,
 'localparam int TOTAL=EXP_SLOTS+2;',
 'mem_valid_o=rst_ni&&hold_valid_q;',
 'if(hold_valid_q)begin mem_request_o=slots_q[hold_index_q].request;mem_request_o.id=16\'(hold_index_q);end',
 'if(physical_fire)begin assert(slots_q[hold_index_q].valid&&!slots_q[hold_index_q].sent)',
 'if(!hold_valid_q&&selection>=0)begin hold_valid_q<=1;hold_index_q<=INDEX_W\'(selection);')
exact(service, 'rsp_ready_o=(mmu_response_ready&&!mmu_flush)||bus_state_q==BUS_WAIT;')
results={}
for n in (3,4,6):
 s='(set-logic QF_BV)\n'
 s+='\n'.join(f'(declare-const sent{i} Bool)\n(declare-const guard{i} Bool)' for i in range(n))
 s+='''
(declare-const held (_ BitVec 3))
(declare-const holder Bool)
(declare-const local_up Bool)
(declare-const quiet Bool)
(declare-const exhausted Bool)
(declare-const recycle_hold Bool)
(declare-const ext_ready Bool)
(declare-const bus_wait Bool)
(declare-const mmu_ready Bool)
(declare-const mmu_flush Bool)
(define-fun ordinary_rsp_ready () Bool (or (and mmu_ready (not mmu_flush)) bus_wait))
'''
 S=' '.join(f'(=> (= held #b{i:03b}) (not sent{i}))' for i in range(n))
 K=' '.join(f'(not guard{i})' for i in range(n))
 equal=' '.join(f'(= sent{i} guard{i})' for i in range(n))
 vals=' '.join(f'(= held #b{i:03b})' for i in range(n))
 s+=f'''
(define-fun free () Bool (or {K}))
(define-fun base-ready () Bool (and local_up (not quiet) (not exhausted) (not recycle_hold)))
(define-fun bound-ready () Bool (and base-ready free ext_ready))
(assert (=> holder (and (or {vals}) {S})))
'''
 # Indexing guard<i> by the adapter's local ID uses the previous exact
 # owner-coupling induction and one-to-one mapping, not guard array indices.
 step=f'(assert (and {equal}))\n'
 tests={
 'unsent-holder-cannot-be-blocked-by-guard-full':(step+'(assert (and holder (not free)))','unsat'),
 'external-ready-lifts-to-adapter':(step+'(assert (and holder base-ready ext-ready (not bound-ready)))'.replace('ext-ready','ext_ready'),'unsat'),
 'normal-data-wait-responsive':('(assert (and bus_wait (not ordinary_rsp_ready)))','unsat'),
 'recycle-wait-still-possible':(step+'(assert (and holder local_up (not quiet) ext_ready recycle_hold (not bound-ready)))','sat'),
 'drop-owner-coupling-guard-full-control':('(assert (and holder (not free)))','sat')
 }
 for case,(body,want) in tests.items():
  f=out/(f'{n}-'+case+'.smt2');f.write_text(s+body+'\n(check-sat)\n')
  got=subprocess.check_output([str(z3),str(f)],text=True).strip()
  assert got==want,(n,case,got)
  results[f'{n}:{case}']=got
rece={'scope':'Lift external-ready bound through equal capacity and per-ID coupling in operating (not QUIET/recycling/exhausted) cycles. Ordinary BUS_WAIT response cone, not MMU or upstream service admission.',
 'tested_candidate':'6468285166334f80b05d4eead917baf05ac46f52',
 'prior_adapter_send_bound':'3R + 2', 'bindings_sha256':{p:sha256((root/p).read_bytes()).hexdigest() for p in (core,adapter,service)},
 'results':results,'solver':subprocess.check_output([str(z3),'-version'],text=True).strip()}
(out/'receipt.json').write_text(json.dumps(rece,indent=2)+'\n')
print(results)
