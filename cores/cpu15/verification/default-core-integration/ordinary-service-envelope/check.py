"""Compose separately proved ordinary-service bounds under explicit fairness."""
from hashlib import sha256
from pathlib import Path
import json,re,subprocess,sys
root,z3,out,prior=map(Path,sys.argv[1:]);out.mkdir(exist_ok=True,parents=True)
candidate='6468285166334f80b05d4eead917baf05ac46f52'
base='cores/cpu15/rtl/policy_integrated/cpu15_policy_service.sv'
src=(root/base).read_text()
def norm(x):return re.sub(r'\s+','',re.sub(r'//[^\n]*','',x))
def one(*shapes):
 s=norm(src)
 for val in shapes:assert s.count(norm(val))==1,val
one('''data_q<=data_req_i;master_q<=M_DATA;request_q<=data_req_i.request;turn_q<=0;bus_state_q<=BUS_SEND;''',
 '''fetch_q<=fetch_req_i;fetch_context_q<=context_q;master_q<=M_FETCH;va_q<=fetch_req_i.address;store_q<=0;size_q<=fetch_req_i.size;''',
 '''translate_q<=translate_req_i;master_q<=M_TRANSLATE;va_q<=translate_req_i.va;store_q<=translate_req_i.store;size_q<=translate_req_i.size;''',
 'BUS_XREQ:if(mmu_ready)bus_state_q<=BUS_XWAIT;',
 'BUS_XWAIT:if(mmu_result||bypass_translation_q)begin',
 '''translate_response_q.fault<=mmu_fault||!pmp_allow;
            translate_response_q.cause<=mmu_fault?mmu_cause:(store_q?64'd7:64'd5);translate_response_q.tval<=va_q;bus_state_q<=BUS_IDLE;''',
 'BUS_SEND:if(req_ready_i)bus_state_q<=BUS_WAIT;',
 'BUS_WAIT:if(rsp_valid_i)begin bus_state_q<=BUS_IDLE;',
 'data_response_valid_q<=1;data_response_q.token<=data_q.token;',
 'else if(master_q==M_FETCH)begin fetch_response_valid_q<=1;fetch_response_q<=',
 'if(bus_state_q==BUS_IDLE&&!(serial_issue_i.valid&&serial_ready_o))begin')
def digest(p):return sha256(p.read_bytes()).hexdigest()
checklist={
 'ordinary-slot-composition':'persistent-ordinary-first-or-second-eligible-edge',
 'sv39-service-bound':'stable-progress-strictly-decreases-rank',
 'service-queued-admission':'persistent-eligible-class-wins-by-third-opportunity',
}
linked={}
for name,key in checklist.items():
 p=prior/name/'receipt.json';r=json.loads(p.read_bytes())
 assert r['candidate']==candidate and r['results'][key]=='unsat'
 for q,h in r['source_sha256'].items():assert digest(root/q)==h,q
 linked[name]=digest(p)
m='''(set-logic QF_LIA)
(declare-const R Int)
(declare-const D Int)
(declare-const Q Int)
(declare-const ongoing Int)
(declare-const intervening-one Int)
(declare-const intervening-two Int)
(declare-const response-buffer Int)
(declare-const page-one Int)
(declare-const page-two Int)
(declare-const page-three Int)
(declare-const lower Int)
(declare-const local-overhead Int)
(declare-const service-class Int)
(declare-const serial-delay Int)
(define-fun H () Int (+ (* 3 R) D 5))
(define-fun B () Int (+ (* 4 H) 6))
(define-fun walk () Int (+ page-one page-two page-three))
(define-fun service () Int (+ local-overhead
   (ite (= service-class 0) (+ walk lower) (ite (= service-class 1) walk lower))))
(define-fun admitted-by () Int (+ ongoing intervening-one intervening-two))
(define-fun presented-by () Int (+ admitted-by service))
(assert (and (> R 0) (>= D 0) (>= Q 0)))
(assert (and (<= 0 service-class) (<= service-class 2)))
(assert (and (<= 0 page-one H) (<= 0 page-two H) (<= 0 page-three H) (<= 0 lower H) (<= 0 local-overhead 6)))
(assert (and (<= 0 ongoing B) (<= 0 intervening-one B) (<= 0 intervening-two B) (<= 0 response-buffer Q)))
'''
q={
 'ordinary-fetch-translate-or-data-service-bounded':('(assert (> service B))','unsat'),
 'ordinary-eligible-offer-admitted-within-three-service-windows':('(assert (> admitted-by (* 3 B)))','unsat'),
 'ordinary-response-presented-by-four-service-windows':('(assert (> presented-by (* 4 B)))','unsat'),
 'endpoint-consumption-adds-only-declared-response-envelope':('(assert (> (+ presented-by response-buffer) (+ (* 4 B) Q)))','unsat'),
 'longest-fetch-can-include-three-walk-reads-and-one-demand-read':('(assert (and (= service-class 0) (= page-one H) (= page-two H) (= page-three H) (= lower H) (= local-overhead 6) (= service B)))','sat'),
 'unbounded-serial-preemption-is-not-covered':('(assert (and (> serial-delay 0) (> (+ presented-by serial-delay) (* 4 B))))','sat')
}
r={}
for name,(x,want) in q.items():
 f=out/(name+'.smt2');f.write_text(m+x+'\n(check-sat)\n')
 got=subprocess.check_output([str(z3),str(f)],text=True).strip();assert got==want,(name,got,want)
 r[name]=got
receipt={'candidate':candidate,'source_sha256':{base:digest(root/base)},'premise_receipt_sha256':linked,
 'scope':'Conservative ordinary service composition while the candidate stays enabled, no serial preemption/reset/flush or response-buffer ineligibility during the measured wait. No platform guarantee on provider or endpoint bounds.',
 'terms':{'physical':'H=3R+D+5','ordinary_service':'B=4H+6','ordinary_admission':'3B','response_presented':'4B','response_consumed':'4B+Q'},
 'solver':subprocess.check_output([str(z3),'-version'],text=True).strip(),'results':r}
(out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
print(r)
