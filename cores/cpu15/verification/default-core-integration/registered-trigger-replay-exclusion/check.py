"""Classify the registered-controller trigger/replay coincidence precisely."""
from hashlib import sha256
from pathlib import Path
import json,re,subprocess,sys
root,z3,out=map(Path,sys.argv[1:4]);out.mkdir(exist_ok=True,parents=True)
prior_path=(Path(sys.argv[4]) if len(sys.argv)>4 else
 Path(__file__).resolve().parents[2]/'runahead-active-exclusion'/'candidate.json')
prior_raw=prior_path.read_bytes()
prior=json.loads(prior_raw)
p='cores/cpu15/rtl/policy_integrated/'
core=p+'cpu15_policy_core.sv';pred=p+'cpu15_policy_prediction_control.sv'
ctl='cores/cpu15/rtl/runahead/cpu15_runahead_controller.sv'
linked={'core':core,'backend':p+'cpu15_policy_backend.sv','predictor':pred,'controller':ctl}
assert prior['sources_sha256']=={k:sha256((root/rel).read_bytes()).hexdigest() for k,rel in linked.items()}
base={r['case']:r['result'] for r in prior['checked']}
assert all(base[k]=='unsat' for k in ('reset-establishes-exclusion','step-preserves-exclusion',
 'no-entry-with-existing-cohort','no-admission-during-entry-or-active'))

def norm(s):return re.sub(r'\s+','',re.sub(r'//[^\n]*','',s))
def pin(p,*items):
 s=norm((root/p).read_text())
 for x in items:assert s.count(norm(x))==1,(p,x)
pin(core,
 'assign ra_trigger=ra_trigger_q&&ra_active;',
 'ra_trigger_q<=ra_active&&!ra_restore&&runahead_response_o.valid&&runahead_response_o.class_id==0&& runahead_response_o.owner==ra_physical_owner_q;',
 '.trigger_valid_i(ra_trigger),.trigger_ready_o(ra_trigger_ready),',
 'runahead_debug_o.trigger_return=ra_trigger_accepted;')
pin(pred,
 'assign replay_valid_o=active_q&&tracker_replay_valid;',
 'assign tracker_replay_ready=replay_valid_o&&(repair_ack_i||',
 'debug_o.replay_requested=replay_valid_o;debug_o.replay_accepted=tracker_replay_ready;')
pin(ctl,
 'trigger_accepted_o=trigger_valid_i && trigger_ready_o &&',
 'trigger_rejected_o=trigger_valid_i && trigger_ready_o && !trigger_accepted_o;')
m='''(set-logic QF_UF)
(declare-const active-ra Bool)
(declare-const active-vp Bool)
(declare-const registered Bool)
(declare-const ready Bool)
(declare-const owner-state-valid Bool)
(declare-const tracker-ask-replay Bool)
(declare-const repair-or-redirect Bool)
(declare-const physical-ordinary-match Bool)
(declare-const restoring Bool)
(declare-const branch Bool)
(declare-const trap Bool)
(declare-const irq Bool)
(define-fun controller-trigger-accepted () Bool (and active-ra registered ready owner-state-valid))
(define-fun request-replay () Bool (and active-vp tracker-ask-replay))
(define-fun accept-replay () Bool (and request-replay repair-or-redirect))
(define-fun register-next () Bool (and active-ra (not restoring) physical-ordinary-match))
'''
inv='(assert (not (and active-ra active-vp)))\n'
tests={
 'registered-controller-trigger-excludes-live-value-replay-request':(inv+'(assert (and controller-trigger-accepted request-replay))','unsat'),
 'registered-controller-trigger-excludes-value-replay-ack':(inv+'(assert (and controller-trigger-accepted accept-replay))','unsat'),
 'registered-all-events-cell-unreachable':(inv+'(assert (and branch trap irq controller-trigger-accepted accept-replay))','unsat'),
 'restore-suppresses-future-trigger-register':('(assert (and restoring register-next))','unsat'),
 'removed-active-exclusion-control':('(assert (and controller-trigger-accepted accept-replay))','sat'),
 'physical-return-is-not-same-as-controller-event':(inv+'(assert (and physical-ordinary-match request-replay (not controller-trigger-accepted)))','sat'),
 'physical-restore-suppression-allowed':(inv+'(assert (and active-ra restoring physical-ordinary-match (not register-next)))','sat')
}
results={}
for n,(tail,want) in tests.items():
 f=out/(n+'.smt2');f.write_text(m+tail+'\n(check-sat)\n')
 got=subprocess.check_output([str(z3),str(f)],text=True).strip();assert got==want,(n,got,want)
 results[n]=got
receipt={'candidate':'6468285166334f80b05d4eead917baf05ac46f52',
 'scope':'Projection using the prior source-bound active-cohort exclusion as a premise. Registered runahead controller trigger acceptance cannot overlap ordinary value-prediction replay request or acknowledgement. A physical transport return is distinct; SAT does not prove such a schedule is reachable.',
 'active_exclusion_proof_sha256':sha256(prior_raw).hexdigest(),
 'source_sha256':{p:sha256((root/p).read_bytes()).hexdigest() for p in linked.values()},
 'solver':subprocess.check_output([str(z3),'-version'],text=True).strip(),'results':results}
(out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
print(results)
