"""Source-bound, per-ID induction for adapter/epoch-guard ownership coupling."""
from hashlib import sha256
from pathlib import Path
import json,re,subprocess,sys
root,z3,out=map(Path,sys.argv[1:]);out.mkdir(parents=True,exist_ok=True)
core='cores/cpu15/rtl/policy_integrated/cpu15_policy_core.sv'
adapter='cores/cpu15/rtl/policy_integrated/cpu15_policy_adapter.sv'
def norm(s):return re.sub(r'\s+','',re.sub(r'//[^\n]*','',s))
def exact(f,*snips):
 s=norm((root/f).read_text())
 for x in snips:
  if s.count(norm(x))!=1:raise ValueError((f,x))
exact(core,
 '.core_req_valid_i(ra_bus_valid),.core_req_ready_o(ra_bus_ready),.core_req_i(ra_bus_request),',
 '.core_rsp_valid_o(ra_bus_response_valid),.core_rsp_ready_i(ra_bus_response_ready),.core_rsp_o(ra_bus_response),',
 '.mem_valid_o(ra_bus_valid),.mem_ready_i(ra_bus_ready),.mem_request_o(ra_bus_request),',
 '.mem_response_valid_i(ra_bus_response_valid),.mem_response_ready_o(ra_bus_response_ready),.mem_response_i(ra_bus_response),',
 'if(!core_reset_no)ra_controller_rst_q<=0; else ra_controller_rst_q<=1;',
 'assign req_valid_o=local_rst_no&&state_q!=QUIET&&free_slot>=0&&!tag_exhausted_o&&!recycle_hold_q&&core_req_valid_i;',
 'assign core_req_ready_o=local_rst_no&&state_q!=QUIET&&free_slot>=0&&!tag_exhausted_o&&!recycle_hold_q&&req_ready_i;',
 'assign accepted=req_valid_o&&req_ready_i;',
 'assign new_response=response_slot<0&&accepted&&rsp_i.id==next_tag_q[15:0];',
 'assign matched=response_slot>=0||new_response;',
 'assign core_rsp_valid_o=local_rst_no&&rsp_valid_i&&matched;',
 'assign returned=core_rsp_valid_o&&core_rsp_ready_i;',
 'core_rsp_o.id=response_slot>=0?local_id_q[response_slot]:new_response?core_req_i.id:16\'b0;',
 'for(int i=0;i<SLOTS;i++)begin live_q[i]<=0;local_id_q[i]<=0;external_id_q[i]<=0;end',
 'live_q[free_slot]<=1;local_id_q[free_slot]<=core_req_i.id;external_id_q[free_slot]<=next_tag_q[15:0];',
 'if(response_slot>=0)live_q[response_slot]<=0; else live_q[free_slot]<=0;',
 'assert(!active_q&&!(|occupied_i)&&external_coherent_idle_i)')
exact(adapter,
 'mem_request_o.id=16\'(hold_index_q);end',
 'physical_fire=mem_valid_o&&mem_ready_i;',
 'response_index=int\'(mem_response_i.id);response_matches=0;',
 'response_matches=slots_q[response_index].valid&&(slots_q[response_index].sent||(physical_fire&&int\'(hold_index_q)==response_index));',
 'response_fire=mem_response_valid_i&&mem_response_ready_o&&response_matches;',
 'assert(slots_q[hold_index_q].valid&&!slots_q[hold_index_q].sent)',
 'slots_q[hold_index_q].sent<=1;hold_valid_q<=0;',
 'slots_q[response_index].valid<=0;slots_q[response_index].sent<=0;',
 "for(int i=0;i<TOTAL;i++)slots_q[i]<='0;")
base='''(set-logic QF_BV)
(declare-const id (_ BitVec 3))
(declare-const cap (_ BitVec 3))
(declare-const send_id (_ BitVec 3))
(declare-const old_response_id (_ BitVec 3))
(declare-const guard_up Bool)
(declare-const adapter_up Bool)
(declare-const memory_ready Bool)
(declare-const route_ready Bool)
(declare-const hold_offer Bool)
(declare-const provider_valid Bool)
(declare-const valid Bool)
(declare-const sent Bool)
(declare-const guard_owner Bool)
(declare-const existing_external_match Bool)
(declare-const fresh_external_match Bool)
(declare-const consumer_ready Bool)
(define-fun A () Bool (and valid sent))
(define-fun G () Bool guard_owner)
(define-fun ready () Bool (and guard_up route_ready memory_ready))
(define-fun send_valid () Bool (and adapter_up hold_offer))
(define-fun accepted () Bool (and send_valid ready))
(define-fun physical-fire () Bool (and send_valid ready))
(define-fun here-send () Bool (and accepted (= send_id id)))
(define-fun match-new () Bool (and (not existing_external_match) accepted fresh_external_match))
(define-fun translated-id () (_ BitVec 3) (ite existing_external_match old_response_id send_id))
(define-fun valid-return () Bool (and guard_up provider_valid (or existing_external_match match-new)))
(define-fun here-offer () Bool (and valid-return (= translated-id id)))
(define-fun adapter-match () Bool (and valid (or sent here-send)))
(define-fun upstream-ready () Bool (ite adapter-match (and adapter_up consumer_ready) adapter_up))
(define-fun guard-ret () Bool (and here-offer upstream-ready))
(define-fun adapter-ret () Bool (and here-offer upstream-ready adapter-match))
(define-fun A-next () Bool (and (or A here-send) (not adapter-ret)))
(define-fun G-next () Bool (and (or G here-send) (not guard-ret)))
(assert (or (= cap #b011) (= cap #b100) (= cap #b110)))
(assert (bvult id cap))
(assert (=> accepted (bvult send_id cap)))
(assert (=> existing_external_match (bvult old_response_id cap)))
; old guard lookup names a real physical owner; a new offer selects an
; admitted, unsent slot. This also states the injection/range premises.
(assert (=> (and existing_external_match (= old_response_id id)) G))
(assert (=> here-send (and valid (not sent))))
'''
inv='(assert (= A G))\n'
checks={
 'same-functional-accept-boundary':('(assert (distinct accepted physical-fire))','unsat'),
 'same-matched-retirement-boundary':(inv+'(assert (distinct guard-ret adapter-ret))','unsat'),
 'sent-to-guard-owner-inductive':(inv+'(assert (distinct A-next G-next))','unsat'),
 'stale-provider-response-never-terminates':('(assert (and provider_valid (not existing_external_match) (not match-new) (or guard-ret adapter-ret)))','unsat'),
 'fresh-response-cannot-match-before-acceptance':('(assert (and (not accepted) match-new))','unsat'),
 'zero-latency-fresh-response-both-drain':(inv+'(assert (and here-send provider_valid (not existing_external_match) fresh_external_match consumer_ready (or A-next G-next)))','unsat'),
 'backpressured-zero-latency-retains-both':(inv+'(assert (and here-send provider_valid (not existing_external_match) fresh_external_match (not consumer_ready) (not (and A-next G-next))))','unsat'),
 'existing-response-precedes-fresh-match':('(assert (and existing_external_match fresh_external_match match-new))','unsat'),
 'zero-latency-response-genuine-cover':(inv+'(assert (and here-send match-new provider_valid consumer_ready guard-ret adapter-ret))','sat'),
 'orthogonal-same-edge-return-and-new-accept-cover':(inv+'(assert (and G accepted provider_valid existing_external_match (= old_response_id id) (distinct send_id id) adapter-ret))','sat'),
 'guard-wrong-local-owner-mutant-breaks-match':('(assert (and G (not A) existing_external_match (= old_response_id id) provider_valid guard_up adapter_up guard-ret (not adapter-ret)))','sat'),
 'fresh-lookup-without-acceptance-would-be-unsafe':(inv+'(assert (and (not accepted) (not existing_external_match) fresh_external_match provider_valid guard_up adapter_up (not A)))','sat'),
}
results={}
for n,(body,expected) in checks.items():
 f=out/(n+'.smt2');f.write_text(base+body+'\n(check-sat)\n')
 status=subprocess.check_output([str(z3),str(f)],text=True).strip()
 assert status==expected,(n,status)
 results[n]=status
receipt={'candidate':'6468285166334f80b05d4eead917baf05ac46f52','scope':'Projected per-local-ID adapter/guard handshakes and sent/live induction during operating cycles; initial equality from cold reset. External fresh-epoch authority, reset-release transitions and provider latency are separate.',
 'sources_sha256':{f:sha256((root/f).read_bytes()).hexdigest() for f in (adapter,core)},
 'results':results,'solver':subprocess.check_output([str(z3),'-version'],text=True).strip()}
(out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
print(results)
