"""Source-bound functional PC/domain tag and predictor replacement proof."""
from pathlib import Path
from hashlib import sha256
import json,re,subprocess,sys
root,z3,out=map(Path,sys.argv[1:]);out.mkdir(exist_ok=True,parents=True)
p='cores/cpu15/rtl/cpu15_value_predictor.sv'
b='cores/cpu15/rtl/policy_integrated/'
core=b+'cpu15_policy_core.sv';control=b+'cpu15_policy_prediction_control.sv'
def norm(s):return re.sub(r'\s+','',re.sub(r'//[^\n]*','',s))
def check(p,*xs):
 s=norm((root/p).read_text())
 for x in xs:assert s.count(norm(x))==1,(p,x)
check(core,"assign policy_domain={2'b00,policy_effective_privilege,policy_state.label};")
check(control,
 '.lookup_valid_i(head_i.valid&&head_i.eligible),.lookup_pc_i(head_i.pc),',
 '.lookup_domain_i(head_i.owner.domain),.lookup_hit_o(predictor_hit),',
 '.train_squashed_i(1\'b0),.train_pc_i(training_i.pc),.train_domain_i(domain_i),',
 '.flush_all_i(table_flush_i),.flush_domain_valid_i(1\'b0),.flush_domain_i(16\'b0)')
check(p,
 'train_accepted_o = rst_n && enable_i && train_valid_i && train_committed_i && train_value_valid_i && train_order_valid_i && !train_squashed_i && !flush_all_i && !(flush_domain_valid_i && (flush_domain_i == train_domain_i));',
 '''if (rst_n && enable_i && lookup_valid_i && !flush_all_i &&
            !(flush_domain_valid_i && (flush_domain_i == lookup_domain_i)) &&
            valid_q[lookup_index] &&
            (pc_q[lookup_index] == lookup_pc_i) &&
            (domain_q[lookup_index] == lookup_domain_i)) begin''',
 "lookup_hit_o = 1'b0; predict_valid_o = 1'b0; predict_value_o = '0; confidence_o = '0;",
 "if (confidence_q[lookup_index] >= PRED_THRESHOLD) begin predict_valid_o = 1'b1; predict_value_o = value_q[lookup_index];",
 "if (train_accepted_o && (train_index == INDEX_BITS'(entry))) begin valid_q[entry] <= 1'b1; pc_q[entry] <= train_pc_i; domain_q[entry] <= train_domain_i; value_q[entry] <= train_value_i;",
 '''if (valid_q[entry] && (pc_q[entry] == train_pc_i) &&
                        (domain_q[entry] == train_domain_i) &&
                        (value_q[entry] == train_value_i)) begin
                        confidence_q[entry] <= (confidence_q[entry] == CONF_MAX) ?
                            CONF_MAX : confidence_q[entry] + CONF_BITS'(1);
                    end else begin confidence_q[entry] <= '0; end''',
 "end else if (flush_domain_valid_i && valid_q[entry] && (domain_q[entry] == flush_domain_i)) begin valid_q[entry] <= 1'b0;",
 "if (!rst_n || flush_all_i) begin for (int unsigned entry = 0; entry < ENTRIES; entry++) begin valid_q[entry] <= 1'b0;")
m='''(set-logic QF_BV)
(declare-const rst Bool)
(declare-const enable Bool)
(declare-const lookup-valid Bool)
(declare-const old-valid Bool)
(declare-const flush-all Bool)
(declare-const flush-domain-valid Bool)
(declare-const committed Bool)
(declare-const value-qualified Bool)
(declare-const order-qualified Bool)
(declare-const squashed Bool)
(declare-const training Bool)
(declare-const train-index-match Bool)
(declare-const old-pc (_ BitVec 64))
(declare-const lookup-pc (_ BitVec 64))
(declare-const train-pc (_ BitVec 64))
(declare-const old-domain (_ BitVec 16))
(declare-const lookup-domain (_ BitVec 16))
(declare-const train-domain (_ BitVec 16))
(declare-const flushed-domain (_ BitVec 16))
(declare-const old-value (_ BitVec 64))
(declare-const train-value (_ BitVec 64))
(declare-const old-confidence (_ BitVec 2))
(declare-const threshold (_ BitVec 2))
(assert (not (= threshold #b00)))
(define-fun hit-base () Bool (and rst enable lookup-valid (not flush-all)
 (not (and flush-domain-valid (= flushed-domain lookup-domain))) old-valid (= old-pc lookup-pc)))
(define-fun hit () Bool (and hit-base (= old-domain lookup-domain)))
(define-fun prediction () Bool (and hit (bvuge old-confidence threshold)))
(define-fun value-out () (_ BitVec 64) (ite prediction old-value (_ bv0 64)))
(define-fun accepted () Bool (and rst enable training committed value-qualified order-qualified
 (not squashed) (not flush-all) (not (and flush-domain-valid (= flushed-domain train-domain)))))
(define-fun installed () Bool (and accepted train-index-match))
(define-fun same-history-value () Bool
 (and old-valid (= old-pc train-pc) (= old-domain train-domain) (= old-value train-value)))
(define-fun next-confidence () (_ BitVec 2)
 (ite (or (not rst) flush-all) #b00
  (ite installed
   (ite same-history-value (ite (= old-confidence #b11) #b11 (bvadd old-confidence #b01)) #b00)
   (ite (and flush-domain-valid old-valid (= old-domain flushed-domain)) #b00 old-confidence))))
(define-fun next-value () (_ BitVec 64)
 (ite (or (not rst) flush-all) (_ bv0 64)
  (ite installed train-value
   (ite (and flush-domain-valid old-valid (= old-domain flushed-domain)) (_ bv0 64) old-value))))
(define-fun next-domain () (_ BitVec 16)
 (ite (or (not rst) flush-all) (_ bv0 16)
  (ite installed train-domain
   (ite (and flush-domain-valid old-valid (= old-domain flushed-domain)) (_ bv0 16) old-domain))))
'''
q={
 'selected-slot-with-different-domain-never-hits-or-discloses-value':('(assert (and (not (= old-domain lookup-domain)) (or hit prediction (not (= value-out (_ bv0 64))))))','unsat'),
 'selected-slot-with-different-full-pc-never-hits':('(assert (and (not (= old-pc lookup-pc)) hit))','unsat'),
 'different-domain-replacement-does-not-inherit-confidence-or-data':('(assert (and installed (not (= old-domain train-domain)) (or (not (= next-confidence #b00)) (not (= next-value train-value)) (not (= next-domain train-domain)))))','unsat'),
 'disable-or-global-flush-blocks-training-and-hit':('(assert (and (or (not rst) (not enable) flush-all) (or hit accepted)))','unsat'),
 'squashed-or-unqualified-training-cannot-install':('(assert (and (or squashed (not value-qualified) (not order-qualified) (not committed)) installed))','unsat'),
 'removing-tag-check-would-allow-cross-domain-hit':('(assert (and hit-base (not (= old-domain lookup-domain)) (bvuge old-confidence threshold)))','sat'),
 'authorized-new-domain-may-eject-another-domain-entry':('(assert (and old-valid installed (not (= old-domain train-domain)) (= old-pc train-pc) (not (= old-value train-value)) (= next-confidence #b00)))','sat'),
 'same-tag-saturating-training-observable':('(assert (and installed same-history-value (= old-confidence #b11) (= next-confidence #b11)))','sat')
}
results={}
for n,(tail,want) in q.items():
 f=out/(n+'.smt2');f.write_text(m+tail+'\n(check-sat)\n')
 got=subprocess.check_output([str(z3),str(f)],text=True).strip();assert got==want,(n,got,want)
 results[n]=got
r={'candidate':'6468285166334f80b05d4eead917baf05ac46f52',
 'scope':'Functional selected-slot projection for full PC/domain tags, data and confidence. Collision may be arbitrary. No claim of timing or eviction isolation, complete OS context lifecycle, or proof of every architectural training caller.',
 'source_sha256':{k:sha256((root/k).read_bytes()).hexdigest() for k in (p,core,control)},
 'solver':subprocess.check_output([str(z3),'-version'],text=True).strip(),'results':results}
(out/'receipt.json').write_text(json.dumps(r,indent=2)+'\n')
print(results)
