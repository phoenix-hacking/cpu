import argparse,hashlib,json,subprocess
from pathlib import Path
P=argparse.ArgumentParser()
P.add_argument('--control',type=Path,required=True)
P.add_argument('--backend',type=Path,required=True)
P.add_argument('--lsq',type=Path,required=True)
P.add_argument('--core',type=Path,required=True)
P.add_argument('--solver',required=True)
P.add_argument('--out',type=Path,required=True)
a=P.parse_args()
sources={k:getattr(a,k).read_text() for k in ('control','backend','lsq','core')}
def need(k,x):
    assert x in ' '.join(sources[k].split()),x
need('control','assign order_failure=active_q&&order_valid_i&&order_token_i==owner_q.token&&!order_ok_i;')
need('control','assign retirement_allow_o=!cancel_pending_q&&(!active_q|| (actual_seen_q&&actual_match_q&&!actual_fault_q&&order_seen_q&&order_legal_q&& !offered_failure&&!order_failure));')
need('control','assign store_block_o=active_q||cancel_pending_q||admitted;')
need('backend',"blocked=flush_i||!value_retirement_allow;r='0;")
need('backend','if(!blocked&&commit_ready_i&&count_q!=0&&queue_q[head_q].done)begin')
need('lsq','if(value_prediction_query_valid_i&&replay_valid_o&&replay_token_o==value_prediction_query_token_i)begin value_prediction_order_valid_o=1;value_prediction_order_ok_o=0;')
need('lsq','if(d[candidate].store)wait_load=!live_i[candidate].head||!d[candidate].data_valid||value_prediction_store_block_i;')
need('core','.value_prediction_store_block_i(value_prediction_store_block||ra_barrier),')
a.out.mkdir(parents=True,exist_ok=True)
cases=[]
body="""
(set-logic QF_BV)
(declare-const active Bool)
(declare-const matched Bool)
(declare-const actual-seen Bool)
(declare-const actual-fault Bool)
(declare-const order-seen Bool)
(declare-const order-legal Bool)
(declare-const pending-cancel Bool)
(declare-const offered-failure Bool)
(declare-const admitted Bool)
(declare-const order-valid Bool)
(declare-const order-ok Bool)
(declare-const recovering Bool)
(declare-const valid-commit-prefix Bool)
(declare-const core-flush Bool)
(declare-const older-store-present Bool)
(declare-const store-eligible Bool)
(declare-const ra-barrier Bool)
(declare-const owner (_ BitVec 64))
(declare-const feedback (_ BitVec 64))
(define-fun same-owner-negative () Bool (and active order-valid (= owner feedback) (not order-ok)))
(define-fun settled-positive () Bool
  (and actual-seen matched (not actual-fault) order-seen order-legal (not offered-failure)))
(define-fun retirement-allowed () Bool
  (and (not pending-cancel) (or (not active) (and settled-positive (not same-owner-negative)))))
(define-fun new-store-blocked () Bool (or active pending-cancel admitted ra-barrier))
(define-fun head-can-retire () Bool (and (not core-flush) valid-commit-prefix retirement-allowed))
(define-fun store-admission () Bool (and store-eligible (not new-store-blocked)))
"""
revoke="""
(assert (and active actual-seen matched order-seen order-legal order-valid (not order-ok)
             (= owner feedback) (not pending-cancel) (not actual-fault) (not offered-failure)
             valid-commit-prefix (not core-flush)))
"""
def solve(n,x,expected):
    path=a.out/(n+'.smt2')
    path.write_text(body+x+'\n(check-sat)\n')
    got=subprocess.check_output([a.solver,str(path)],text=True).strip()
    assert got==expected,(n,got)
    cases.append(dict(name=n,outcome=got,query_sha256=hashlib.sha256(path.read_bytes()).hexdigest()))
solve('same-edge-revocation-blocks-even-equal-value',revoke+'(assert head-can-retire)','unsat')
solve('retiring-as-if-no-current-negative-negative-control',revoke+'(assert (and (not core-flush) valid-commit-prefix (not pending-cancel) (or (not active) settled-positive)))','sat')
solve('other-owner-is-not-this-revocation',revoke.replace('(= owner feedback)','(not (= owner feedback))')+'(assert head-can-retire)','sat')
solve('positive-verdict-can-retire',revoke.replace('(not order-ok)','order-ok')+'(assert head-can-retire)','sat')
solve('active-prevents-fresh-store-eligibility',revoke+'(assert store-eligible)(assert store-admission)','unsat')
r={'scope':'Conditional combinational cone: on actual LSQ same-owner negative, retirement is disallowed even after previous positive and equal value; fresh store admission is blocked. Does not prove which memory/provider event generates the LSQ negative or withdraw already held store traffic.',
   'source_sha256':{k:hashlib.sha256(getattr(a,k).read_bytes()).hexdigest() for k in sources},
   'solver':subprocess.check_output([a.solver,'--version'],text=True).strip(),'queries':cases}
(a.out/'receipt.json').write_text(json.dumps(r,indent=2)+'\n')
print('CPU15_ORDER_REVOCATION_CONE_PASS 2 exclusions plus 3 satisfiable controls')
