import argparse,hashlib,json,subprocess
from pathlib import Path
P=argparse.ArgumentParser()
for k in ('core','backend','predictor','controller'):
 P.add_argument('--'+k,type=Path,required=True)
P.add_argument('--solver',required=True)
P.add_argument('--out',type=Path,required=True)
a=P.parse_args()
sources={k:' '.join(getattr(a,k).read_text().split()) for k in ('core','backend','predictor','controller')}
def check(k,s):
 assert s in sources[k],(k,s)
for s in [
 '.value_prediction_enable_i(policy_value_enable&&!ra_barrier)',
 'assign ra_active=ra_state!=0;',
 'assign ra_barrier=ra_active||ra_enter;',
 'assign ra_enter=ra_entry_valid&&ra_entry_ready;',
 'assign ra_entry_valid=ra_candidate&&',
 'ra_state==0&&!admission_stop_o&&!irq_pending&& !value_prediction_busy&&',
 '.commit_ready_i(commit_ready_i&&!ra_barrier)',
 '.value_prediction_store_block_i(value_prediction_store_block||ra_barrier)'
]:
 check('core',s)
check('backend','assign value_scope_enable=value_prediction_enable_i&&mode_i==MODE_CENTRAL&&HART_ID==0;')
for s in ['assign busy_o=active_q||cancel_pending_q||tracker_live;','assign alloc_valid=enable_i&&',
          'assign admitted=alloc_valid&&alloc_ready;', 'if(admitted)begin active_q<=1;', 'if(!rst_ni)begin active_q<=0;']:
 check('predictor',s)
check('controller','state_q<=NORMAL; reason_q<=NONE;')
check('controller','NORMAL: begin if (warm_reset_i) begin warm_reset_done_o<=1; epoch_clear_o<=1; end if (entry_valid_i && entry_ready_o) begin state_q<=ENTRY;')
a.out.mkdir(parents=True,exist_ok=True)
body="""
(set-logic QF_BV)
(declare-const vp Bool)
(declare-const tracker-busy Bool)
(declare-const cancel-pending Bool)
(declare-const ra Bool)
(declare-const other-entry-required Bool)
(declare-const other-vp-required Bool)
(declare-const vp-clear Bool)
(declare-const ra-stops Bool)
(declare-const reset Bool)
(declare-const normal-commit Bool)
(declare-const held-transport Bool)
(define-fun busy () Bool (or vp tracker-busy cancel-pending))
(define-fun entry () Bool (and (not ra) (not busy) other-entry-required (not reset)))
(define-fun barrier () Bool (or ra entry))
(define-fun admit () Bool (and (not barrier) other-vp-required (not reset)))
(define-fun next-vp () Bool (and (not reset) (or vp admit) (not vp-clear)))
(define-fun next-ra () Bool (and (not reset) (or entry (and ra (not ra-stops)))))
(define-fun allowed-retirement () Bool (and normal-commit (not barrier)))
(define-fun bad-entry () Bool (and (not ra) other-entry-required (not reset)))
(define-fun bad-admit () Bool (and (not ra) other-vp-required (not reset)))
(define-fun next-vp-bad-admit () Bool (and (not reset) (or vp bad-admit) (not vp-clear)))
"""
def solve(name,tail,want):
 q=a.out/(name+'.smt2')
 q.write_text(body.strip()+'\n'+tail+'\n(check-sat)\n')
 got=subprocess.check_output([a.solver,str(q)],text=True).strip()
 assert got==want,(name,got)
 return dict(case=name,result=got,query_sha256=hashlib.sha256(q.read_bytes()).hexdigest())
rows=[
 solve('reset-establishes-exclusion','(assert reset)(assert (or next-vp next-ra))','unsat'),
 solve('step-preserves-exclusion','(assert (not (and vp ra)))(assert (and next-vp next-ra))','unsat'),
 solve('no-entry-with-existing-cohort','(assert vp)(assert entry)','unsat'),
 solve('no-admission-during-entry-or-active','(assert barrier)(assert admit)','unsat'),
 solve('no-fresh-retirement-under-barrier','(assert barrier)(assert allowed-retirement)','unsat'),
 solve('removed-entry-busy-control','(assert (not (and vp ra)))(assert (and bad-entry next-vp))(assert (not entry))','sat'),
 solve('removed-same-edge-admission-barrier-control','(assert (not (and vp ra)))(assert (and next-ra next-vp-bad-admit))(assert (not next-vp))','sat'),
 solve('held-transport-not-excluded','(assert (and (not vp) ra held-transport))','sat'),
 solve('can-enter-normally','(assert entry)','sat'),
]
r={'scope':'Inductive Boolean projection of active ordinary value prediction versus runahead controller entry-through-restore, not a full sequential RTL equivalence proof.',
   'limit':'An already held/returning physical transport is not constrained. No proof here of trigger lifetimes after restore, cancellation service, or whole-core ordering.',
   'sources_sha256':{k:hashlib.sha256(getattr(a,k).read_bytes()).hexdigest() for k in sources},
   'solver':subprocess.check_output([a.solver,'--version'],text=True).strip(),'checked':rows}
(a.out/'receipt.json').write_text(json.dumps(r,indent=2)+'\n')
print('CPU15_RUNAHEAD_ACTIVE_EXCLUSION_PASS no_cohort_overlap=1 held_transport_not_excluded=1')
