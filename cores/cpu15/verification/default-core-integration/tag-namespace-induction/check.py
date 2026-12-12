"""Check fresh tag namespace invariants at the exact policy guard boundary."""
from pathlib import Path
from hashlib import sha256
import json,re,subprocess,sys
root,z3,out=map(Path,sys.argv[1:]);out.mkdir(exist_ok=True,parents=True)
p='cores/cpu15/rtl/policy_integrated/cpu15_policy_core.sv'
whole=(root/p).read_text(); section=whole[whole.index('module cpu15_policy_warm_epoch_guard #('):]
def norm(s):return re.sub(r'\s+','',re.sub(r'//[^\n]*','',s))
s=norm(section)
def pin(*shapes):
 for q in shapes:assert s.count(norm(q))==1,q
pin('assign tag_exhausted_o=next_tag_q>=17\'(MAX_TAGS);',
 'assign recycle_request_o=cold_rst_ni&&tag_exhausted_o&&!active_q&&!rsp_valid_i&& external_coherent_idle_i&&!recycle_hold_q&&state_q!=RESET_LOCAL&&state_q!=EPOCH_LOCKED;',
 'assign req_valid_o=local_rst_no&&state_q!=QUIET&&free_slot>=0&&!tag_exhausted_o&&!recycle_hold_q&&core_req_valid_i;',
 'assign accepted=req_valid_o&&req_ready_i;',
 'if(recycle_hold_q&&!recycle_ack_i)recycle_hold_q<=0;',
 'assert(recycle_request_o)else $fatal(1,"CPU14_RESET_RECYCLE_ACK_WITHOUT_BARRIER");',
 'next_tag_q<=0;recycle_hold_q<=1;recycles_o<=recycles_o+1;',
 'live_q[free_slot]<=1;local_id_q[free_slot]<=core_req_i.id;external_id_q[free_slot]<=next_tag_q[15:0];',
 "next_tag_q<=next_tag_q+1'b1;accepted_o<=accepted_o+1;",
 'assign new_response=response_slot<0&&accepted&&rsp_i.id==next_tag_q[15:0];',
 'assign matched=response_slot>=0||new_response;',
 'assign stale=rsp_valid_i&&rsp_ready_o&&!matched;')
assert len(re.findall(r'\bnext_tag_q\s*<=',section))==3
body='''(set-logic QF_BV)
(declare-const n (_ BitVec 17))
(declare-const tag (_ BitVec 16))
(declare-const response-id (_ BitVec 16))
(declare-const cold-up Bool)
(declare-const local-up Bool)
(declare-const quiet Bool)
(declare-const held Bool)
(declare-const any-live Bool)
(declare-const tracked-live Bool)
(declare-const free-slot Bool)
(declare-const slot-selected Bool)
(declare-const old-return-to-slot Bool)
(declare-const request Bool)
(declare-const provider-ready Bool)
(declare-const response Bool)
(declare-const old-match Bool)
(declare-const provider-idle Bool)
(declare-const ack Bool)
(declare-const waiter-ready Bool)
(define-fun exhaust () Bool (bvuge n LIMIT))
(define-fun permit () Bool (and cold-up local-up (not quiet) free-slot (not exhaust) request provider-ready))
(define-fun accepted () Bool (and permit (not held)))
(define-fun recycle-request () Bool
 (and cold-up local-up exhaust (not any-live) (not response) provider-idle (not held)))
(define-fun new-epoch () Bool (and cold-up ack (not held)))
(define-fun next-n () (_ BitVec 17)
 (ite (not cold-up) (_ bv0 17) (ite accepted (bvadd n (_ bv1 17)) (ite new-epoch (_ bv0 17) n))))
(define-fun hold-next () Bool (and cold-up ack (or held new-epoch)))
(define-fun fresh () Bool (and (not old-match) accepted (= response-id ((_ extract 15 0) n))))
(define-fun matched () Bool (or old-match fresh))
(define-fun consume () Bool (and cold-up response (or (not matched) (and local-up waiter-ready))))
(define-fun stale () Bool (and consume (not matched)))
(define-fun slot-live-next () Bool
 (and cold-up (or (and tracked-live (not old-return-to-slot)) (and accepted slot-selected (not (and fresh consume))))))
(define-fun tag-next () (_ BitVec 16) (ite (and accepted slot-selected) ((_ extract 15 0) n) tag))
(assert (=> tracked-live any-live))
(assert (=> slot-selected (not tracked-live)))
(assert (=> new-epoch recycle-request))
(assert (bvule n LIMIT))
(assert (=> tracked-live (bvult ((_ zero_extend 1) tag) n)))
'''
queries={
 'allocated-counter-stays-in-range':('(assert (bvugt next-n LIMIT))','unsat'),
 'every-retained-or-new-tag-less-than-next-counter':('(assert (and slot-live-next (not (bvult ((_ zero_extend 1) tag-next) next-n))))','unsat'),
 'fresh-physical-tag-cannot-alias-live-before-barrier':('(assert (and accepted tracked-live (= ((_ extract 15 0) n) tag)))','unsat'),
 'qualified-ack-has-no-live-entry-no-response-and-no-admission':('(assert (and new-epoch (or any-live response accepted)))','unsat'),
 'request-remains-blocked-while-ack-hold-is-set':('(assert (and held accepted))','unsat'),
 'nonmatching-old-response-is-consumed-not-accepted':('(assert (and cold-up response (not old-match) (not fresh) (not stale)))','unsat'),
 'same-edge-eligible-fresh-match-supported':('(assert (and accepted fresh response consume))','sat'),
 'ack-release-gate-is-material-after-resetting-count':('(assert (and held (= n (_ bv0 17)) permit (not accepted)))','sat'),
 'numeric-tag-can-be-used-again-in-certified-epoch':('(assert (and accepted (= n (_ bv0 17)) (= response-id (_ bv0 16)) fresh))','sat')
}
r={}
for limit in (1,2,7,65536):
 header=f'(set-logic QF_BV)\n(define-fun LIMIT () (_ BitVec 17) (_ bv{limit} 17))\n'
 for name,(q,want) in queries.items():
  f=out/f't{limit}-{name}.smt2';f.write_text(header+body.split('\n',1)[1]+q+'\n(check-sat)\n')
  got=subprocess.check_output([str(z3),str(f)],text=True).strip();assert got==want,(limit,name,got,want)
  r[f'{limit}:{name}']=got
rr={'candidate':'6468285166334f80b05d4eead917baf05ac46f52','scope':'Operating-interval source projection of monotone counters and per-slot tags. Certification must cover extinct provider work and prior duplicates; after certificate the numeric ID can repeat. No proof of provider discipline, all reset sequencing or arbitrary whole-core recovery.',
  'source_sha256':{p:sha256((root/p).read_bytes()).hexdigest()},'solver':subprocess.check_output([str(z3),'-version'],text=True).strip(),'results':r}
(out/'receipt.json').write_text(json.dumps(rr,indent=2)+'\n')
print({k:list(r.values()).count(k) for k in ('unsat','sat')})
