"""Check initial ENTRY implies an ordinary owner; keep later ENTRY distinct."""
from hashlib import sha256
from pathlib import Path
import json,re,subprocess,sys
root,z3,out=map(Path,sys.argv[1:]);out.mkdir(parents=True,exist_ok=True)
paths=[
 'cores/cpu15/rtl/policy_integrated/cpu15_policy_core.sv',
 'cores/cpu15/rtl/policy_integrated/cpu15_policy_adapter.sv',
 'cores/cpu15/rtl/runahead/cpu15_runahead_controller.sv',
]
def norm(x):return re.sub(r'\s+','',re.sub(r'//[^\n]*','',x))
def pin(f,*snips):
 src=norm((root/f).read_text())
 for x in snips:
  assert src.count(norm(x))==1,(f,x)
core,adapter,controller=paths
pin(core,
 'assign ra_entry_valid=ra_candidate&&ra_wait_token_q==ra_head.owner.token&&ra_wait_q>=64\'(RUNAHEAD_THRESHOLD);',
 'assign ra_enter=ra_entry_valid&&ra_entry_ready;',
 'ra_core_pending&&ra_core_sent&&ra_pending_request.kind==MEM_READ&&!ra_pending_request.instruction&&',
 '!(ra_retry_q&&ra_head.pc==ra_retry_pc_q)&&!core_rsp_valid;',
 '.trigger_valid_i(ra_trigger),.trigger_ready_o(ra_trigger_ready),.trigger_owner_i(ra_controller_owner),',
 '.core_pending_o(ra_core_pending),.core_sent_o(ra_core_sent),.core_pending_request_o(ra_pending_request),',
 '.core_response_valid_o(core_rsp_valid),.core_response_ready_i(core_rsp_ready),.core_response_o(core_rsp),',
 'ra_trigger_q<=ra_active&&!ra_restore&&runahead_response_o.valid&&runahead_response_o.class_id==0&&runahead_response_o.owner==ra_physical_owner_q;')
pin(adapter,
 'core_pending_o=slots_q[0].valid;core_sent_o=slots_q[0].valid&&slots_q[0].sent;',
 'core_response_valid_o=mem_response_valid_i&&rst_ni;',
 'response_fire=mem_response_valid_i&&mem_response_ready_o&&response_matches;',
 'if(response_fire)begin slots_q[response_index].valid<=0;slots_q[response_index].sent<=0;slots_q[response_index].killed<=0;end')
pin(controller,
 'entry_ready_o=rst_n && state_q==NORMAL && eligible && !cancel_i && !warm_reset_i && !budget_stop_i && !trigger_accepted_o;',
 'if (entry_valid_i && entry_ready_o) begin state_q<=ENTRY; owner_q<=entry_owner_i;',
 'if (checkpoint_ack_accepted_o) begin if (stop_now || reason_q!=NONE) state_q<=DRAIN; else state_q<=EXPLORE; end',
 'if (trigger_accepted_o) reason_now=TRIGGER;')
s='''(set-logic QF_UF)
(declare-const up Bool)
(declare-const normal Bool)
(declare-const entry_state Bool)
(declare-const warm Bool)
(declare-const other_eligible Bool)
(declare-const other_block Bool)
(declare-const offered Bool)
(declare-const adapter_sent Bool)
(declare-const guard_owner Bool)
(declare-const ordinary_response_valid Bool)
(declare-const ordinary_response_ready Bool)
(declare-const checkpoint_ack Bool)
(declare-const stop_now Bool)
(declare-const other_exit_reason Bool)
(define-fun enter () Bool (and up normal offered other_eligible (not other_block) (not warm)
                              adapter_sent (not ordinary_response_valid)))
(define-fun original_return () Bool (and ordinary_response_valid ordinary_response_ready))
(define-fun sent_next () Bool (and up adapter_sent (not original_return)))
(define-fun owner_next () Bool (and up guard_owner (not original_return)))
(define-fun first_entry () Bool enter)
(define-fun enter_explore () Bool (and up entry_state checkpoint_ack (not stop_now) (not other_exit_reason)))
(assert (not (and normal entry_state)))
; Reuse the checked prior adapter/guard operating-cycle correspondence.
(assert (= adapter_sent guard_owner))
; This formula concerns the original slot only, with no warm/cold epoch
; change during the transition. Other traffic might hold other slots.
(assert (=> original_return adapter_sent))
'''
tests={
 'first-entry-requires-original-physical-owner':('(assert (and first_entry (not owner_next)))','unsat'),
 'accepted-entry-cannot-lose-root-on-its-admission-edge':('(assert (and enter original_return))','unsat'),
 'warm-cannot-coadmit-new-entry-from-normal':('(assert (and warm enter))','unsat'),
 'later-entry-with-original-drained-is-not-excluded':('(assert (and up entry_state adapter_sent original_return (not checkpoint_ack) (not sent_next)))','sat'),
 'first-explore-zero-root-with-same-edge-checkpoint-ack-not-excluded':('(assert (and enter_explore original_return (not owner_next)))','sat'),
 'remove-outstanding-test-would-admit-no-owner':('(assert (and up normal offered other_eligible (not other_block) (not warm) (not adapter_sent) (not ordinary_response_valid)))','sat')
}
results={}
for n,(body,want) in tests.items():
 f=out/(n+'.smt2');f.write_text(s+body+'\n(check-sat)\n')
 got=subprocess.check_output([str(z3),str(f)],text=True).strip()
 assert got==want,(n,got)
 results[n]=got
r={'scope':'Project first ENTRY only, exact candidate operating-cycle physical-owner pairing premise. A later ENTRY or same-edge acknowledge and return into EXPLORE is not excluded.',
 'tested_candidate':'6468285166334f80b05d4eead917baf05ac46f52','sources_sha256':{p:sha256((root/p).read_bytes()).hexdigest() for p in paths},
 'solver':subprocess.check_output([str(z3),'-version'],text=True).strip(),'results':results}
(out/'receipt.json').write_text(json.dumps(r,indent=2)+'\n')
print(results)
