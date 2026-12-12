#!/usr/bin/env python3
"""Extract checked guard forms then prove their finite synchronous projection."""
import hashlib,json,re,subprocess,sys
from pathlib import Path
backend,core,z3,out=map(Path,sys.argv[1:5])
out.mkdir(exist_ok=True,parents=True)
def exact(path,snippets):
    s=re.sub(r'\s+','',re.sub(r'//[^\n]*','',path.read_text()))
    for v in snippets:
        q=re.sub(r'\s+','',v)
        assert s.count(q)==1,(path.name,v)
exact(backend,[
    'assign selective_eligible=repair_plan&&selective_context_ok_i&&mode_i==MODE_CENTRAL&& !predictive_enable_i&&!fusion_enable_i&&!value_table_flush_i&&!runahead_restore_i&& current_repair_eligible();',
    'assign selective_fire=selective_eligible&&repair_root_ready;',
    "assign selective_wait=selective_eligible&&!repair_root_ready&&repair_deferral_q<3'd4;",
    "if(!rst_ni||!selective_wait)repair_deferral_q<=0; else repair_deferral_q<=repair_deferral_q+1'b1;",
    'if(replay_live&&!selective_fire&&!selective_wait)begin redirect_valid_o=1;redirect_pc_o=effective_replay_pc;redirect_token_o=effective_replay_token;redirect_inclusive_o=1;end',
    '.competing_redirect_i(replay_valid_i||retiring_flush||flush_i)',
])
exact(core,['.selective_context_ok_i(!irq_pending&&!ra_barrier&&!admission_stop_o)'])
guard="""(set-logic QF_BV)
(declare-const plan Bool)
(declare-const candidate Bool)
(declare-const central Bool)
(declare-const ordinary Bool)
(declare-const fusion Bool)
(declare-const table_flush Bool)
(declare-const restore Bool)
(declare-const irq Bool)
(declare-const ra_barrier Bool)
(declare-const admission_stop Bool)
(define-fun eligible () Bool (and plan candidate central (not ordinary) (not fusion)
  (not table_flush) (not restore) (not irq) (not ra_barrier) (not admission_stop)))
(define-fun fire ((ready Bool)) Bool (and eligible ready))
(define-fun wait ((ready Bool) (n (_ BitVec 3))) Bool (and eligible (not ready) (bvult n #b100)))
(define-fun step ((rst_n Bool) (ready Bool) (n (_ BitVec 3))) (_ BitVec 3)
  (ite (and rst_n (wait ready n)) (bvadd n #b001) #b000))
; Conditional initial replay fallback branch, before the branch-candidate priority loop.
(define-fun fallback ((live Bool) (flush Bool) (retiring_flush Bool) (ready Bool) (n (_ BitVec 3))) Bool
  (and live (not flush) (not retiring_flush) (not (fire ready)) (not (wait ready n))))
(declare-const n (_ BitVec 3))
(declare-const ready Bool)
(declare-const rst_n Bool)
"""
seq="""(define-fun n0 () (_ BitVec 3) #b000)
(define-fun n1 () (_ BitVec 3) (step true false n0))
(define-fun n2 () (_ BitVec 3) (step true false n1))
(define-fun n3 () (_ BitVec 3) (step true false n2))
(define-fun n4 () (_ BitVec 3) (step true false n3))
(assert eligible)
"""
cases={
 'reset-establishes-counter-bound':('(assert (not (= (step false ready n) #b000)))','unsat'),
 'step-preserves-counter-bound':('(assert (and (bvule n #b100) (bvugt (step rst_n ready n) #b100)))','unsat'),
 'fire-wait-exclusive':('(assert (and (fire ready) (wait ready n)))','unsat'),
 'unsupported-context-never-defers':('(assert (and (or irq ra_barrier admission_stop ordinary fusion table_flush restore (not central)) (or (fire ready) (wait ready n))))','unsat'),
 'root-ready-fires-without-wait':('(assert (and eligible ready (or (not (fire ready)) (wait ready n))))','unsat'),
 'four-waits-then-inclusive-fallback-branch':(seq+'(assert (not (and (wait false n0) (wait false n1) (wait false n2) (wait false n3) (fallback true false false false n4))))','unsat'),
 'expired-window-with-ready-root-still-fires':(seq+'(assert (not (fire true)))','unsat'),
 'ordinary-nondeferred-fallback-can-occur':('(assert (and ordinary (fallback true false false false n)))','sat'),
 'missing-timeout-control':(seq+'(define-fun broken-wait ((ready Bool)) Bool (and eligible (not ready)))\n(assert (and (= n4 #b100) (broken-wait false)))','sat'),
}
reports={}
for name,(s,want) in cases.items():
    f=out/(name+'.smt2')
    f.write_text(guard+s+'\n(check-sat)\n')
    got=subprocess.check_output([str(z3),str(f)],text=True).strip()
    assert got==want,(name,got,want)
    reports[name]=got
sha=lambda p: hashlib.sha256(p.read_bytes()).hexdigest()
m={'scope':'Exact-source guarded counter projection and initial inclusive fallback branch. Assumes known-valued guards, live effective replay and no competing flush for deadline. Does not prove planner inputs, final redirect arbitration, provider response latency, or full CPU15 V008.',
   'candidate_commit':'6468285166334f80b05d4eead917baf05ac46f52',
   'sources':{p.name:sha(p) for p in (backend,core)},'solver':subprocess.check_output([str(z3),'-version'],text=True).strip(),
   'results':reports}
(out/'receipt.json').write_text(json.dumps(m,indent=2)+'\n')
print(json.dumps(reports))
