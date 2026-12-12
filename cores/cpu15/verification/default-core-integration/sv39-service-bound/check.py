"""Source-bound rank for the ordinary CPU15 Sv39 page walker."""
from hashlib import sha256
from pathlib import Path
import json,re,subprocess,sys
root,z3,out=map(Path,sys.argv[1:]);out.mkdir(parents=True,exist_ok=True)
m='cores/cpu05/rtl/cpu05_mmu.sv'
s='cores/cpu15/rtl/policy_integrated/cpu15_policy_service.sv'
def norm(x):return re.sub(r'\s+','',re.sub(r'//[^\n]*','',x))
def exact(p,*items):
 src=norm((root/p).read_text())
 for x in items:assert src.count(norm(x))==1,(p,x)
exact(m,
 'ready_o=(state==IDLE); valid_o=(state==DONE);',
 'mem_valid_o=(state==SEND)&&pmp_allow;',
 'mem_ready_o=(state==WAIT_RSP);',
 'walks_o<=walks_o+1; level<=2; global_seen<=0;',
 'else if(mem_ready_i)state<=WAIT_RSP;',
 'if(!pmp_allow)begin fault_q<=1; cause_q<=access_cause; state<=DONE; end',
 'WAIT_RSP:if(mem_valid_i)begin if(sfence_i || walk_epoch!=epoch)begin',
 'restarts_o<=restarts_o+1; level<=2; global_seen<=0;',
 'end else if(mem_rsp_i.error)begin fault_q<=1; cause_q<=access_cause; state<=DONE; end',
 'else if(invalid_pte)begin fault_q<=1; cause_q<=page_cause; state<=DONE; end',
 "else if(pte[1]||pte[3])begin pa_q<=compose(result_ppn,level,saved_va[29:0]); state<=DONE;",

 'end else if(level==0 || pte[7:6]!=0 || pte[4])begin fault_q<=1; cause_q<=page_cause; state<=DONE; end',
 'level<=level-1; global_seen<=global_seen|pte[5];',
 'walk_address<={8\'b0,pte[53:10],12\'b0}+{52\'b0,next_vpn,3\'b0}; state<=SEND;',
 'DONE:if(ready_i)state<=IDLE;')
assert len(re.findall(r'\blevel\s*<=',(root/m).read_text()))==4
exact(s,
 'mmu_valid=bus_state_q==BUS_XREQ;mmu_result_ready=bus_state_q==BUS_XWAIT&&!bypass_translation_q;',
 'mmu_memory_ready=req_ready_i&&mmu_memory_valid;rsp_ready_o=(mmu_response_ready&&!mmu_flush)||bus_state_q==BUS_WAIT;',
 '.valid_o(mmu_result),.ready_i(mmu_result_ready),',
 '.mem_valid_i(rsp_valid_i&&!mmu_flush),.mem_ready_o(mmu_response_ready),',
 'BUS_XREQ:if(mmu_ready)bus_state_q<=BUS_XWAIT;',
 'BUS_XWAIT:if(mmu_result||bypass_translation_q)begin',
 'translate_response_q.fault<=mmu_fault||!pmp_allow;')
model='''(set-logic QF_LIA)
(define-fun send () Int 0)
(define-fun wait-rsp () Int 1)
(define-fun done () Int 2)
(declare-const st Int)
(declare-const level Int)
(declare-const pmp Bool)
(declare-const accept Bool)
(declare-const response Bool)
(declare-const stale Bool)
(declare-const valid-nonleaf Bool)
(define-fun next-level () Int
  (ite (and (= st wait-rsp) response) (ite stale 2 (ite (and valid-nonleaf (> level 0)) (- level 1) level)) level))
(define-fun next-state () Int
  (ite (= st send) (ite pmp (ite accept wait-rsp send) done)
    (ite (= st wait-rsp) (ite response (ite (or stale (and valid-nonleaf (> level 0))) send done) wait-rsp) done)))
(define-fun rank ((s Int) (l Int)) Int
  (ite (= s done) 0 (+ (* 2 l) (ite (= s send) 2 1))))
(define-fun progress () Bool (or (and (= st send) (or (not pmp) accept)) (and (= st wait-rsp) response)))
(assert (and (<= 0 st) (<= st 2) (<= 0 level) (<= level 2)))
'''
queries={
 'stable-progress-strictly-decreases-rank':('(assert (and (not stale) progress (>= (rank next-state next-level) (rank st level))))','unsat'),
 'initial-work-at-most-six-phase-progress-steps':('(assert (> (rank send 2) 6))','unsat'),
 'valid-continuation-spends-one-level':('(assert (and (= st wait-rsp) response (not stale) valid-nonleaf (> level 0) (not (= next-level (- level 1)))))','unsat'),
 'level-zero-terminal-even-for-nonleaf':('(assert (and (= st wait-rsp) response (not stale) valid-nonleaf (= level 0) (not (= next-state done))))','unsat'),
 'waiting-without-progress-cannot-consume-rank':('(assert (and (not progress) (not (= (rank next-state next-level) (rank st level)))))','unsat'),
 'three-level-path-exists':('(assert (and (= st wait-rsp) response (not stale) valid-nonleaf (= level 2) (= next-level 1) (= next-state send)))','sat'),
 'repeated-epoch-mismatch-can-restore-full-rank':('(assert (and (= st wait-rsp) response stale (= level 0) (= next-state send) (= (rank next-state next-level) 6)))','sat'),
 'no-provider-response-can-stall':('(assert (and (= st wait-rsp) (not response) (= (rank next-state next-level) (rank st level))))','sat'),
 'pmp-denied-translates-to-local-terminal':('(assert (and (= st send) (not pmp) (= next-state done)))','sat')
}
results={}
for name,(tail,want) in queries.items():
 f=out/(name+'.smt2');f.write_text(model+tail+'\n(check-sat)\n')
 got=subprocess.check_output([str(z3),str(f)],text=True).strip();assert got==want,(name,got,want)
 results[name]=got
r={'candidate':'6468285166334f80b05d4eead917baf05ac46f52',
   'scope':'Inductive rank projection of an already accepted, stable-epoch translation. At most three accepted memory PTE reads; a cycle bound requires finite send and return, no SFENCE/reset, and current result consumption. No whole-RTL liveness claim.',
   'source_sha256':{p:sha256((root/p).read_bytes()).hexdigest() for p in (m,s)},
   'solver':subprocess.check_output([str(z3),'-version'],text=True).strip(),'results':results}
(out/'receipt.json').write_text(json.dumps(r,indent=2)+'\n')
print(results)
