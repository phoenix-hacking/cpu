"""Inductive ROB prefix and age checks for the standalone CPU15 backend.

The projection reasons about an arbitrary physical slot. Tokens are unsigned
integers in [1, 2**64-1], with a separate bit-vector proof of the allocation bound.
The allocator may stall on any lane. No operand readiness is assumed.
"""
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

solver, directory = sys.argv[1:]
out = Path(directory)
out.mkdir(parents=True, exist_ok=True)
backend = Path('rtl/cpu15_replay_backend.sv')
rtl = backend.read_text()


def normalize(text):
    return re.sub(r'\s+', '', re.sub('//[^\n]*', '', text))


source = normalize(rtl)
for anchor in (
    'return (head+distance)%ENTRIES;',
    'return slot==ENTRIES-1?0:slot+1;',
    'head_q<=0;tail_q<=0;count_q<=0;token_q<=1;',
    "for(int i=0;i<ENTRIES;i++)queue_q[i]<='0;",
    'head_q<=head_d;tail_q<=tail_d;count_q<=count_d;',
    'head_d=head_q;tail_d=tail_q;count_d=count_q;',
    'queue_d[idx].valid=0;',
    'for(int lane=0;lane<WIDTH;lane++)if(lane<retire_number)head_d=next_slot(head_d);',
    'count_d=count_q-retire_number;',
    'if(recover&&!flush_i&&!retire_flush)begin',
    '(queue_d[i].token>branch_token||(recovery_inclusive&&queue_d[i].token==branch_token))',
    'queue_d[i].valid=0;removed++;',
    'count_d=count_d-removed;tail_d=age_slot(head_d,count_d);',
    'if(flush_i||retire_flush)begin for(int i=0;i<ENTRIES;i++)queue_d[i].valid=0;count_d=0;tail_d=head_d;',
    'if(!recover&&!selective_fire&&!selective_wait)begin',
    'for(int lane=0;lane<WIDTH;lane++)if(lane==0||allocation_o[lane-1].valid)begin',
    'can_accept=!token_stop_o&&count_d<ENTRIES&&(!destination_needed||physical>=0);',
    "fresh='0;fresh.valid=1;fresh.token=token_d;",
    'queue_d[tail_d]=fresh;tail_d=next_slot(tail_d);count_d++;',
    'token_d=token_d+1;',
    'assert(token_d>=token_q&&token_d!=0)',
):
    if source.count(normalize(anchor)) != 1:
        raise SystemExit(f'ROB projection needs review at {anchor}')
for var, count in [('head_d', 2), ('count_d', 4), ('tail_d', 4), ('token_d', 2)]:
    if len(re.findall(r'\b' + var + r'\s*=(?!=)', rtl)) != count:
        raise SystemExit(f'unreviewed write to {var}')

# Let k be the length of the surviving prefix after retirement. The cutoff
# lemma below justifies representing every recovery by such a k, including a
# branch after retirement, an inclusive replay and a full flush. Allowing any
# legal k overapproximates the concrete recovery selector.
relation = """
(set-logic QF_LIA)
(define-fun N () Int DEPTH)
(define-fun W () Int WIDTH)
(define-fun wrap ((x Int)) Int (ite (>= x N) (- x N) x))
(define-fun age ((slot Int) (head Int)) Int (ite (< slot head) (+ N (- slot head)) (- slot head)))
(declare-const h Int)
(declare-const c Int)
(declare-const r Int)
(declare-const k Int)
(declare-const a Int)
(declare-const s Int)
(declare-const recovery Bool)
(declare-const inclusive Bool)
(declare-const cutoff Int)
(declare-const i Int)
(declare-const j Int)
(declare-const x Int)
(declare-const y Int)
(declare-const fresh Int)
(assert (and (<= 0 h) (< h N) (<= 0 s) (< s N) (<= 0 c) (<= c N)))
(assert (and (<= 0 r) (<= r W) (<= r c) (<= 0 k) (<= k (- c r))))
(assert (and (<= 0 a) (<= a W) (<= (+ k a) N)))
(assert (ite recovery (= a 0) (= k (- c r))))
(assert (and (< 0 fresh) (< (+ fresh a) 18446744073709551616)))
(define-fun old-tail () Int (wrap (+ h c)))
(define-fun new-head () Int (wrap (+ h r)))
(define-fun alloc-start () Int (ite recovery (wrap (+ new-head k)) old-tail))
(define-fun new-tail () Int (wrap (+ alloc-start a)))
(define-fun old-age () Int (age s h))
(define-fun surviving () Bool (and (< old-age c) (>= old-age r) (< old-age (+ r k))))
(define-fun allocated () Bool (< (age s alloc-start) a))
(define-fun live-next () Bool (or surviving allocated))
(define-fun keeps ((token Int)) Bool (or (< token cutoff) (and (= token cutoff) (not inclusive))))
(define-fun ages () Bool (and (<= 0 i) (< i j) (< j (+ k a))))
; x, y represent old tokens at ages r+i, r+j when those slots survive.
(assert (=> (and ages (< i k)) (and (< 0 x) (< x fresh))))
(assert (=> (and ages (< j k)) (and (< x y) (< y fresh))))
(define-fun ti () Int (ite (< i k) x (+ fresh (- i k))))
(define-fun tj () Int (ite (< j k) y (+ fresh (- j k))))
"""
checks = {
    'reset-empty': ('(and (= h 0) (= c 0) (or (< old-age c) (not (= old-tail 0))))', 'unsat'),
    'cutoff-is-prefix': ('(and (< 0 x) (< x y) (< y fresh) (keeps y) (not (keeps x)))', 'unsat'),
    'no-live-overwrite': ('(and surviving allocated)', 'unsat'),
    'physical-prefix': ('(xor live-next (< (age s new-head) (+ k a)))', 'unsat'),
    'tail-identity': ('(not (= new-tail (wrap (+ new-head k a))))', 'unsat'),
    'retained-age': ('(and surviving (not (= (age s new-head) (- old-age r))))', 'unsat'),
    'new-age': ('(and allocated (not (= (age s new-head) (+ k (age s alloc-start)))))', 'unsat'),
    'token-order': ('(and ages (not (and (< 0 ti) (< ti tj) (< tj (+ fresh a)))))', 'unsat'),
    'singleton-token': ('(and (= (+ k a) 1) (= i 0) (< 0 x) (< x fresh) (not (< ti (+ fresh a))))', 'unsat'),
    'full-wrap-refill': ('(and (= c N) (= r W) (= a W) (< new-head h) allocated)', 'sat'),
    'redirect-after-retire': ('(and recovery (> r 0) (> k 0) (< k (- c r)) surviving)', 'sat'),
    'bad-allocation-origin': ('(and (> a 0) surviving (< (age s new-head) a))', 'sat'),
    'bad-fresh-token': ('(and ages (= k 0) (not (< ti (- tj 1))))', 'sat'),
}
results = {}
for n in (16, 32):
    for w in (4, 6):
        commands = relation.replace('DEPTH', str(n)).replace('WIDTH', str(w))
        for expr, _ in checks.values():
            commands += f'(push)\n(assert {expr})\n(check-sat)\n(pop)\n'
        key = f'n{n}-w{w}'
        path = out / (key + '.smt2')
        path.write_text(commands)
        actual = subprocess.check_output([solver, str(path)], text=True, timeout=45).split()
        if actual != [v for _, v in checks.values()]:
            raise SystemExit(f'{key} unexpected solver results: {actual}')
        results[key] = dict(zip(checks, actual))
receipt = {'scope': __doc__, 'rtl_sha256': hashlib.sha256(backend.read_bytes()).hexdigest(),
           'solver': subprocess.check_output([solver, '-version'], text=True).strip(), 'results': results}
(out / 'receipt.json').write_text(json.dumps(receipt, indent=2)+'\n')
print('CPU15_ROB_PASS geometries=4 obligations_per_geometry=' + str(len(checks)))
