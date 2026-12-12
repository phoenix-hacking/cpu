"""Source-bound queued service admission projection with opportunity semantics."""
from hashlib import sha256
from pathlib import Path
import json,re,subprocess,sys
root,z3,out=map(Path,sys.argv[1:]);out.mkdir(exist_ok=True,parents=True)
p='cores/cpu15/rtl/policy_integrated/cpu15_policy_service.sv'
src=(root/p).read_text()
def norm(s):return re.sub(r'\s+','',re.sub(r'//[^\n]*','',s))
def one(s):assert norm(src).count(norm(s))==1,s
one('serial_ready_o=bus_state_q==BUS_IDLE&&!serial_active_q;')
one('fetch_ready_o=0;translate_ready_o=0;data_ready_o=0;chosen=-1;')
one('''if(bus_state_q==BUS_IDLE&&!(serial_issue_i.valid&&serial_ready_o))begin
      for(int n=0;n<3;n++)begin
        case((turn_q+n)%3)
          0:if(chosen<0&&fetch_valid_i&&!fetch_response_valid_q)chosen=0;
          1:if(chosen<0&&translate_valid_i&&!translate_response_valid_q)chosen=1;
          2:if(chosen<0&&data_valid_i&&!data_response_valid_q)chosen=2;
          default:;
        endcase
      end
      fetch_ready_o=chosen==0;translate_ready_o=chosen==1;data_ready_o=chosen==2;
    end''')
one('bus_state_q<=BUS_IDLE;master_q<=M_FETCH;turn_q<=0;')
one('turn_q<=1;bypass_translation_q<=0;bus_state_q<=BUS_XREQ;')
one('turn_q<=2;bypass_translation_q<=0;bus_state_q<=BUS_XREQ;')
one('data_q<=data_req_i;master_q<=M_DATA;request_q<=data_req_i.request;turn_q<=0;bus_state_q<=BUS_SEND;')
one('if(data_response_valid_q&&data_rsp_ready_i)data_response_valid_q<=0;')
assert len(re.findall(r'\bturn_q\s*<=',src))==4
s='''(set-logic QF_LIA)
(define-fun next ((q Int)) Int (ite (= q 2) 0 (+ q 1)))
(define-fun dist ((from Int) (to Int)) Int (mod (+ (- to from) 3) 3))
(define-fun req ((i Int) (f Bool) (x Bool) (d Bool)) Bool
  (ite (= i 0) f (ite (= i 1) x d)))
(define-fun pick ((q Int) (f Bool) (x Bool) (d Bool)) Int
  (ite (req q f x d) q
  (ite (req (next q) f x d) (next q)
  (ite (req (next (next q)) f x d) (next (next q)) (- 1)))))
(declare-const start Int)
(declare-const target Int)
(declare-const idle Bool)
(declare-const serial Bool)
(declare-const f0 Bool)
(declare-const x0 Bool)
(declare-const d0 Bool)
(declare-const f1 Bool)
(declare-const x1 Bool)
(declare-const d1 Bool)
(declare-const f2 Bool)
(declare-const x2 Bool)
(declare-const d2 Bool)
(define-fun c0 () Int (pick start f0 x0 d0))
(define-fun t1 () Int (next c0))
(define-fun c1 () Int (pick t1 f1 x1 d1))
(define-fun t2 () Int (next c1))
(define-fun c2 () Int (pick t2 f2 x2 d2))
(define-fun effective () Int (ite (and idle (not serial)) c0 (- 1)))
(define-fun range ((q Int)) Bool (and (<= 0 q) (<= q 2)))
(assert (and (range start) (range target)))
'''
persistent='''(assert (and (req target f0 x0 d0) (req target f1 x1 d1) (req target f2 x2 d2)))
'''
checks={
 'valid-choice-preserves-turn-range':('(assert (range c0))\n(assert (not (range t1)))','unsat'),
 'no-skip-of-earlier-eligible-class':('(assert (and (req target f0 x0 d0) (not (= c0 target)) (>= (dist start c0) (dist start target))))','unsat'),
 'loss-strictly-decreases-rotation-distance':('(assert (and (req target f0 x0 d0) (not (= c0 target)) (>= (dist t1 target) (dist start target))))','unsat'),
 'persistent-eligible-class-wins-by-third-opportunity':(persistent+'(assert (and (not (= c0 target)) (not (= c1 target)) (not (= c2 target))))','unsat'),
 'no-grant-when-busy-or-serial-preempts':('(assert (or (not idle) serial))\n(assert (range effective))','unsat'),
 'third-opportunity-can-be-needed':(persistent+'(assert (= target 2))\n(assert (= start 0))\n(assert (and (not (= c0 target)) (not (= c1 target)) (= c2 target)))','sat'),
 'frozen-turn-control-can-starve-persistent-demand':(persistent+'(assert (= target 2))\n(assert (= start 0))\n(assert (and f0 f1 f2 (not (= c0 target)) (not (= (pick start f1 x1 d1) target)) (not (= (pick start f2 x2 d2) target))))','sat'),
 'serial-preemption-control-defers-despite-eligibility':('(assert idle)\n(assert serial)\n(assert (req target f0 x0 d0))\n(assert (= effective (- 1)))','sat'),
 'occupied-target-buffer-can-defer-a-waiting-offer':('(declare-const raw-demand Bool)\n(declare-const response-buffer-full Bool)\n(assert (and idle (not serial) (= target 2) raw-demand response-buffer-full (not f0) (not x0) (= d0 (and raw-demand (not response-buffer-full))) (= effective (- 1))))','sat')
}
results={}
for name,(q,want) in checks.items():
 f=out/(name+'.smt2');f.write_text(s+q+'\n(check-sat)\n')
 got=subprocess.check_output([str(z3),str(f)],text=True).strip();assert got==want,(name,got,want)
 results[name]=got
receipt={'scope':'Exact-source projection of idle-service arbitration and turn update. The bound covers continuously valid, response-buffer-eligible requests across at least three non-serial BUS_IDLE opportunities, not clock cycles or MMU and provider liveness.',
 'candidate':'6468285166334f80b05d4eead917baf05ac46f52','source_sha256':{p:sha256((root/p).read_bytes()).hexdigest()},
 'solver':subprocess.check_output([str(z3),'-version'],text=True).strip(),'results':results}
(out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
print(results)
