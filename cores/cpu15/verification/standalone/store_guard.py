"""Two exact-source inductive projections for CPU15 fill and store-offer ownership."""
import hashlib,json,re,subprocess,sys
if not __debug__: raise RuntimeError("run without -O to enforce source checks")
from pathlib import Path
root,z3,out=map(Path,sys.argv[1:]);out.mkdir(parents=True,exist_ok=True)
ctl='rtl/standalone/cpu15_runahead_controller.sv'
core='rtl/cpu15_core.sv'
lsq='rtl/standalone/cpu15_lsq.sv'
pipe='rtl/standalone/cpu15_memory_pipeline.sv'
adapter='rtl/standalone/cpu15_policy_adapter.sv'
def norm(s):return re.sub(r'\s+','',re.sub(r'//[^\n]*','',s))
def exact(f,*ss):
 t=norm((root/f).read_text())
 for s in ss:
  assert t.count(norm(s))==1,(f,s)
exact(ctl,
 'if (live_q[i]) begin outstanding_o=outstanding_o+1\'b1;',
 'explore_ready_o=rst_n && state_q==EXPLORE && !stop_now && free_index>=0 && !duplicate;',
 'response_new=response_index<0 && explore_valid_i && explore_ready_o && response_owner_i==explore_owner_i;',
 'response_accepted_o=response_valid_i && response_ready_o && response_index>=0;',
 "for (int i=0;i<EXP_SLOTS;i++) begin live_q[i]<=0; request_owner_q[i]<='0; end",
 'if (explore_valid_i && explore_ready_o) begin live_q[free_index]<=1; request_owner_q[free_index]<=explore_owner_i; end',
 'if (response_accepted_o) live_q[response_index]<=0;',
 "DRAIN: if (outstanding_o=='0) state_q<=RESTORE;",
 'state_q<=ENTRY; owner_q<=entry_owner_i; pc_q<=entry_pc_i;',
 'if (stop_now || reason_q!=NONE) state_q<=DRAIN; else state_q<=EXPLORE;',
 'EXPLORE: if (stop_now) state_q<=DRAIN;',
 'RESTORE: if (restore_valid_o && restore_ready_i) begin state_q<=NORMAL;')
exact(core,
 'assign held_write=data_valid&&data_req.request.kind!=MEM_READ;',
 "assign ra_entry_valid=!held_write&&ra_candidate&&ra_wait_token_q==ra_head.owner.token&&ra_wait_q>=64'(RUNAHEAD_THRESHOLD);",
 'assign ra_enter=ra_entry_valid&&ra_entry_ready;',
 '.data_valid_o(data_valid),.data_ready_i(data_ready),.data_req_o(data_req),',
 '.req_valid_i(data_valid),.req_ready_o(data_ready),.req_i(data_req),',
 'cpu15_runahead_controller #(.OWNER_W(REQUEST_OWNER_W),.PC_W(64),.IMAGE_W(4096),.EXP_SLOTS(EXP_SLOTS+1)) runahead_control(', 'assign ra_active=ra_state!=0;', 'assign ra_barrier=ra_active||ra_enter;',
 '.value_prediction_store_block_i(value_prediction_store_block||ra_barrier)',
 '.explore_valid_i(ra_engine_valid&&ra_engine_ready),.explore_ready_o(ra_explore_ready),',
 '.response_valid_i(ra_engine_response_valid&&ra_engine_response_ready),.response_ready_o(ra_response_ready),',
 '.prefetch_fill_valid_o(ra_fill_valid),.prefetch_fill_address_o(ra_fill_address),',
 'if(runahead_response_o.valid&&runahead_response_o.class_id!=0) assert(ra_response_accepted)else $fatal(1,"CPU15_RA_RESPONSE_ACCOUNTING");')
exact(adapter,
 'response_o.valid=mem_response_valid_i&&mem_response_ready_o;',
 'prefetch_fill_valid_o=response_o.valid&&response_index>=2&&!response_o.killed&&!mem_response_i.error;',
 'return_allow=engine_response_ready_i;',
 'engine_response_valid_o=mem_response_valid_i&&rst_ni;')
exact(pipe, '.translate_rsp_valid_i,.translate_rsp_ready_o,.translate_rsp_i,.data_valid_o,.data_ready_i,.data_req_o,')
exact(lsq,
 'assign data_valid_o=rv_q;',
 'xreq_d=xreq_q;xv_d=xv_q;req_d=req_q;rv_d=rv_q;result_d=result_q;counters_d=counters_q;',
 'if(rv_q&&data_ready_i)begin rv_d=0;issue_o=1;',
 'if(!rv_d&&!issue_o&&!replay_valid_o)begin',
 'if(d[candidate].store)wait_load=!live_i[candidate].head||!d[candidate].data_valid||value_prediction_store_block_i;',
 'rv_d=1;req_d=\'0;req_d.token=d[selected].token;req_d.request.addr=d[selected].pa; req_d.request.kind=d[selected].store?MEM_WRITE:MEM_READ;',
 "req_q<='0;rv_q<=0;result_q<='0;",
 'req_q<=req_d;rv_q<=rv_d;')
t=(root/lsq).read_text()
assert len(re.findall(r'\brv_d\s*=',t))==3
assert len(re.findall(r'\breq_d(?:\.request\.kind)?\s*=\s*',t))==3
s='''(set-logic QF_BV)
; State encodings: normal, entry, explore, drain, restore.
(define-fun N () (_ BitVec 3) #b000)
(define-fun I () (_ BitVec 3) #b001)
(define-fun E () (_ BitVec 3) #b010)
(define-fun D () (_ BitVec 3) #b011)
(define-fun R () (_ BitVec 3) #b100)
(declare-const st (_ BitVec 3))
(declare-const cap (_ BitVec 3))
(declare-const n (_ BitVec 3))
(declare-const up Bool)
(declare-const candidate Bool)
(declare-const rq-valid Bool)
(declare-const rq-store Bool)
(define-fun held-write () Bool (and rq-valid rq-store))
(define-fun enter () Bool (and candidate (not held-write)))
(declare-const ack Bool)
(declare-const stop Bool)
(declare-const restore Bool)
(declare-const admitted Bool)
(declare-const terminal Bool)
(declare-const fill Bool)
; Class-specific fill uses the exact core assertion that mapped
; nonzero physical responses are accepted by the controller.
(define-fun active () Bool (not (= st N)))
(define-fun barrier () Bool (or active enter))
(define-fun n-next () (_ BitVec 3)
 (ite up (bvsub (bvadd n (ite admitted #b001 #b000)) (ite terminal #b001 #b000)) #b000))
(define-fun present ((s (_ BitVec 3))) Bool (or (= s E) (= s D)))
(define-fun inv ((s (_ BitVec 3)) (nn (_ BitVec 3))) Bool (=> (not (present s)) (= nn #b000)))
(define-fun st-next () (_ BitVec 3)
 (ite (not up) N
 (ite (= st N) (ite enter I N)
 (ite (= st I) (ite ack (ite stop D E) I)
 (ite (= st E) (ite stop D E)
 (ite (= st D) (ite (= n #b000) R D)
 (ite restore N R)))))))
(assert (bvule st R))
; Two, three and five controller entries: one fetch plus 1/2/4 exploration slots.
(assert (or (= cap #b010) (= cap #b011) (= cap #b101)))
(assert (bvule n cap))
(assert (=> candidate (and up (= st N))))
(assert (=> admitted (and up (= st E) (bvult n cap) (not stop))))
(assert (=> terminal (and up (or (not (= n #b000)) admitted))))
(assert (=> fill terminal))
; Single registered LSQ request. A successful old request excludes new formation that edge.
(declare-const req-ready Bool)
(declare-const select-store Bool)
(declare-const select-load Bool)
(declare-const vp-block Bool)
(define-fun allow-form () Bool (and up (not rq-valid)))
(define-fun form-write () Bool (and allow-form select-store (not vp-block) (not barrier)))
(define-fun held-write-next () Bool (and up (or form-write (and held-write (not req-ready)))))
(define-fun mutated-form-write () Bool (and allow-form select-store (not vp-block)))
'''
base='(assert (inv st n))\n'
checks={
 'controller-reset-clears-owners':('(assert (not up))\n(assert (not (inv st-next n-next)))','unsat'),
 'controller-owner-count-inductive':(base+'(assert (not (inv st-next n-next)))','unsat'),
 'accepted-fill-not-outside-explore-or-drain':(base+'(assert (and fill (not (present st))))','unsat'),
 'active-runahead-blocks-new-store':('(assert (and barrier form-write))','unsat'),
 'no-held-store-is-inductive-during-barrier':('(assert barrier)\n(assert (not held-write))\n(assert held-write-next)','unsat'),
 'reset-base':('(assert (not up))(assert (and (not (= st-next N)) held-write-next))','unsat'),
 'no-held-store-through-entry-and-active':('(assert (not (and active held-write)))(assert (and (not (= st-next N)) held-write-next))','unsat'),
 'fill-excludes-write-offer':(base+'(assert (not (and active held-write)))(assert (and fill held-write))','unsat'),
 'stalled-write-blocks-entry':('(assert (and candidate held-write (not req-ready) enter))','unsat'),
 'unprotected-entry-counterexample':('(assert (and candidate held-write (not req-ready) held-write-next))','sat'),
 'entry-with-read':('(assert (and rq-valid enter))','sat'),
 'dropping-store-gate-admits-new-write':('(assert (and up active mutated-form-write))','sat'),
 'real-draining-fill-remains-possible':(base+'(assert (and (= st D) fill))','sat')
}
results={}
for name,(body,expected) in checks.items():
 f=out/(name+'.smt2');f.write_text(s+body+'\n(check-sat)\n')
 got=subprocess.check_output([str(z3),str(f)],text=True).strip()
 assert got==expected,(name,got)
 results[name]=got
receipt={'scope':'Standalone CPU15 controller counts, runahead admission and registered LSQ store induction. Assumes matching adapter/controller responses and shared reset. Abstract transition projection only.','solver':subprocess.check_output([str(z3),'-version'],text=True).strip(),'source_sha256':{f:hashlib.sha256((root/f).read_bytes()).hexdigest() for f in (ctl,core,lsq,pipe,adapter)},'results':results}
(out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
print(results)
