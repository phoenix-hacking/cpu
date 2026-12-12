#!/usr/bin/env python3
"""Source-checked inductive projection of adapter slot request kinds/data."""
import hashlib,json,re,subprocess,sys
from pathlib import Path
root,z3,out=map(Path,sys.argv[1:])
out.mkdir(parents=True,exist_ok=True)
adapter='cores/cpu15/rtl/policy_integrated/cpu15_policy_adapter.sv'
engine='cores/cpu15/rtl/runahead_integrated/cpu15_runahead_engine.sv'
core='cores/cpu15/rtl/policy_integrated/cpu15_policy_core.sv'
def norm(s):return re.sub(r'\s+','',re.sub(r'//[^\n]*','',s))
def exact(name,*snippets):
 s=norm((root/name).read_text())
 for k in snippets:assert s.count(norm(k))==1,(name,k)
exact(adapter,
 "admit_index=credit_class==0?0:(credit_class==1?1:free_explore);",
 "for(int i=2;i<TOTAL;i++)if(!slots_q[i].valid&&free_explore<0)free_explore=i;",
 "admitted_request='0; if(credit_class==0)admitted_request=core_request_i; else begin admitted_request.kind=MEM_READ;admitted_request.addr=engine_address_i; admitted_request.size=3;admitted_request.instruction=credit_class==1;end",
 "for(int i=0;i<TOTAL;i++)slots_q[i]<='0;",
 "slots_q[admit_index].valid<=1;slots_q[admit_index].sent<=0;slots_q[admit_index].killed<=0;",
 "slots_q[admit_index].request<=admitted_request;",
 "slots_q[response_index].valid<=0;slots_q[response_index].sent<=0;slots_q[response_index].killed<=0;",
 "if(hold_valid_q)begin mem_request_o=slots_q[hold_index_q].request;mem_request_o.id=16'(hold_index_q);end",
 "if(cancel_explore_i)for(int i=1;i<TOTAL;i++)if(slots_q[i].valid)slots_q[i].killed<=1;",
 "physical_fire=mem_valid_o&&mem_ready_i;")
a=(root/adapter).read_text()
assert len(re.findall(r"slots_q\[[^\]]+\]\.request\s*<=",a))==1, 'request store has another writer'
exact(core,'.engine_sequence_i(ra_engine_sequence),.engine_address_i(ra_engine_address)')
exact(engine,'request_valid_o=rst_ni&&active_i&&!clear_i&& ((state_q==FETCH&&fetch_allowed)||(state_q==PREFETCH&&address_allowed&&!address_poison_q));',
 'temporary_store_valid=state_q==STORE_FINISH&&active_i&&pseudo_ready_i&&rst_ni&&!clear_i&&address_allowed;',
 '.store_address_i(address_q),.store_address_poison_i(address_poison_q),.store_mask_i(memory_mask),')
source='''(set-logic QF_BV)
(declare-const slot (_ BitVec 3))
(declare-const total (_ BitVec 3))
(declare-const cls (_ BitVec 2))
(declare-const free_idx (_ BitVec 3))
(declare-const up Bool)
(declare-const admission Bool)
(declare-const response Bool)
(declare-const canceled Bool)
(declare-const old_valid Bool)
(declare-const old_read Bool)
(declare-const old_wdata (_ BitVec 64))
(declare-const core_read Bool)
(declare-const core_wdata (_ BitVec 64))
(declare-const hold Bool)
(declare-const mem_ready Bool)
(define-fun engine_slot () Bool (not (= slot #b000)))
(define-fun admit_idx () (_ BitVec 3) (ite (= cls #b00) #b000 (ite (= cls #b01) #b001 free_idx)))
(define-fun admit_here () Bool (and admission (= slot admit_idx)))
(define-fun admit_read () Bool (ite (= cls #b00) core_read true))
(define-fun admit_data () (_ BitVec 64) (ite (= cls #b00) core_wdata #x0000000000000000))
(define-fun valid_next () Bool (and up (not response) (or old_valid admit_here)))
(define-fun read_next () Bool (and up (ite admit_here admit_read old_read)))
(define-fun data_next () (_ BitVec 64) (ite up (ite admit_here admit_data old_wdata) #x0000000000000000))
(define-fun good ((v Bool) (is_read Bool) (data (_ BitVec 64))) Bool
 (=> (and v engine_slot) (and is_read (= data #x0000000000000000))))
(define-fun physical_send () Bool (and up hold mem_ready old_valid))
(assert (or (= total #b011) (= total #b100) (= total #b110)))
(assert (bvult slot total))
(assert (=> admission (and (bvule cls #b10) (=> (= cls #b10) (and (bvuge free_idx #b010) (bvult free_idx total))))))
'''
checks={
 'reset-establishes-read-only-invariant':('(assert (and (not up) (not (good valid_next read_next data_next))))','unsat'),
 'inductive-slot-write-invariant':('(assert (good old_valid old_read old_wdata))\n(assert (not (good valid_next read_next data_next)))','unsat'),
 'owned-engine-send-cannot-write':('(assert (good old_valid old_read old_wdata))\n(assert (and physical_send engine_slot (or (not old_read) (not (= old_wdata #x0000000000000000)))))','unsat'),
 'cancel-cannot-change-held-engine-payload':('(assert (good old_valid old_read old_wdata))\n(assert (and up old_valid engine_slot canceled (not admit_here) (or (not read_next) (not (= old_wdata data_next)))))','unsat'),
 'ordinary-slot-still-allows-write':('(assert (and admission (= cls #b00) (= slot #b000) up (not core_read) (not response) valid_next (not read_next)))','sat'),
 'engine-write-admission-control-breaks-invariant':('(assert (and up admit_here (= cls #b10) (not response) valid_next (not (good valid_next false data_next))))','sat')
}
results={}
for name,(s,want) in checks.items():
 f=out/(name+'.smt2');f.write_text(source+s+'\n(check-sat)\n');got=subprocess.check_output([str(z3),str(f)],text=True).strip();assert got==want,(name,got);results[name]=got
m={'candidate_commit':'6468285166334f80b05d4eead917baf05ac46f52','scope':'Inductive one-slot projection: no architectural write from an owned engine request. Valid-slot hold and legitimate free-index premises; covers normal request store/read path separately, not memory ordering or pseudo-store byte history.',
   'source_sha256':{f:hashlib.sha256((root/f).read_bytes()).hexdigest() for f in (adapter,engine,core)},
   'solver':subprocess.check_output([str(z3),'-version'],text=True).strip(),'results':results}
(out/'receipt.json').write_text(json.dumps(m,indent=2)+'\n')
print(json.dumps(results))
