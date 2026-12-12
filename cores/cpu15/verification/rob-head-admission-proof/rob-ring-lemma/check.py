from pathlib import Path
import argparse,hashlib,json,subprocess
ap=argparse.ArgumentParser()
ap.add_argument('--source',type=Path,required=True)
ap.add_argument('--solver',required=True)
ap.add_argument('--out',type=Path,required=True)
a=ap.parse_args()
s=a.source.read_text()
def need(x):
    assert x in s,x
# The proof deliberately projects away completion metadata, memory service,
# select/replay policy, and integer data. Bind all queue geometry operations.
for x in [
    'return (head+distance)%ENTRIES;',
    'queue_d[idx].valid=0;',
    'repeat(retire_number)head_d=next_slot(head_d);',
    'count_d=count_q-retire_number;',
    '(queue_d[i].token>branch_token||(recovery_inclusive&&queue_d[i].token==branch_token)))',
    'queue_d[i].valid=0;removed++;',
    'count_d=count_d-removed;tail_d=age_slot(head_d,count_d);',
    'count_d=0;tail_d=head_d;',
    "fresh='0;fresh.valid=1;fresh.token=token_d;fresh.uop=dispatch_i[lane];",
    'queue_d[tail_d]=fresh;tail_d=next_slot(tail_d);count_d++;',
    'token_d=token_d+1;',
    'assert(token_d>=token_q&&token_d!=0)',
]:
    need(x)
a.out.mkdir(parents=True,exist_ok=True)
results=[]
def solve(name,body,want='unsat'):
    path=a.out/(name+'.smt2')
    path.write_text(body.strip()+'\n(check-sat)\n')
    got=subprocess.check_output([a.solver,str(path)],text=True).strip()
    if got!=want:raise ValueError((name,want,got))
    results.append(dict(case=name,result=got,query_sha256=hashlib.sha256(path.read_bytes()).hexdigest()))
for N in (16,32):
 for W in (4,6):
    ring=f"""
(set-logic QF_LIA)
(declare-const head Int)
(declare-const count Int)
(declare-const pop Int)
(declare-const keep Int)
(declare-const push Int)
(declare-const slot Int)
(assert (and (<= 0 head) (< head {N}) (<= 0 count) (<= count {N})))
(assert (and (<= 0 pop) (<= pop count) (<= pop {W})))
(assert (and (<= 0 keep) (<= keep (- count pop))))
(assert (and (<= 0 push) (<= push {W}) (<= (+ keep push) {N})))
(assert (and (<= 0 slot) (< slot {N})))
(define-fun next-head () Int (mod (+ head pop) {N}))
(define-fun old-age () Int (mod (- slot head) {N}))
(define-fun new-age () Int (mod (- slot next-head) {N}))
(define-fun retains () Bool (and (<= pop old-age) (< old-age (+ pop keep))))
(define-fun appends () Bool (and (<= keep new-age) (< new-age (+ keep push))))
"""
    solve(f'prefix-{N}-{W}',ring+'(assert (not (= (or retains appends) (< new-age (+ keep push)))))')
    solve(f'no-overwrite-{N}-{W}',ring+'(assert (and retains appends))')
    solve(f'wrapped-example-{N}-{W}',ring+f'(assert (= head {N-1}))(assert (= pop 1))(assert (= keep 1))(assert (= push 2))(assert (= next-head 0))','sat')
    solve(f'pop-head-mutant-{N}-{W}',ring+"""
(define-fun bad-age () Int (mod (- slot head) """+str(N)+"""))
(assert (not (= (or retains appends) (< bad-age (+ keep push)))))
""",'sat')
kills="""
(set-logic QF_BV)
(declare-const older (_ BitVec 64))
(declare-const younger (_ BitVec 64))
(declare-const boundary (_ BitVec 64))
(declare-const inclusive Bool)
(assert (bvult older younger))
(define-fun kills ((token (_ BitVec 64))) Bool
  (or (bvugt token boundary) (and inclusive (= token boundary))))
"""
solve('no-hole-recovery-suffix',kills+'(assert (and (kills older) (not (kills younger))))')
solve('reversed-recovery-predicate-control',kills+'(assert (and (bvult older boundary) (not (bvult younger boundary))))','sat')
order="""
(set-logic QF_LIA)
(declare-const older Int)
(declare-const younger Int)
(declare-const issued-next Int)
(declare-const i Int)
(declare-const j Int)
(declare-const kept Int)
(declare-const added Int)
(assert (and (<= 0 older) (< older younger) (< younger issued-next)))
(assert (and (< 0 issued-next) (< (+ issued-next added) 18446744073709551616)))
(assert (and (<= 0 kept) (<= 0 added) (<= 0 i) (< i j) (< j (+ kept added))))
(define-fun geti () Int (ite (< i kept) older (+ issued-next (- i kept))))
(define-fun getj () Int (ite (< j kept) younger (+ issued-next (- j kept))))
"""
solve('ordered-append',order+'(assert (>= geti getj))')
solve('allocated-next-bounds',order+'(assert (>= getj (+ issued-next added)))')
solve('duplicate-dispatch-control',order+'(assert (>= (ite (< i kept) older issued-next) (ite (< j kept) younger issued-next)))','sat')
r={'scope':'Inductive lemma for the abstract ROB-ring projection, using the source-checked retirement prefix, recovery suffix, flush and append operations. Not an RTL netlist equivalence proof. No memory ordering or external provider claim.',
   'source_sha256':hashlib.sha256(a.source.read_bytes()).hexdigest(),
   'parameters':{'entries':[16,32],'dispatch_retire_width':[4,6]},
   'solver':subprocess.check_output([a.solver,'--version'],text=True).strip(),
   'results':results}
(a.out/'receipt.json').write_text(json.dumps(r,indent=2)+'\n')
print('CPU15_ROB_RING_LEMMA_PASS',len(results),'queries')
