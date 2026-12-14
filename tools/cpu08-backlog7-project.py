#!/usr/bin/env python3
"""Exact predicate partitions of the frozen, production-derived CPU8 SMT model.

Only the sole asserted predicate changes.  The source premises, input domains,
state, transition logic and full-width values are unchanged.  Separate solver
theorems establish equivalence of each complete partition with its original
SystemVerilog observer predicate.
"""
from pathlib import Path
import re,gzip
ROOT=Path(__file__).resolve().parents[1]
SOURCE=ROOT/'cores/cpu08/verification/backlog7/proof/step.smt2.gz'
T='cpu08_backlog7_properties'
def sig(n):return f'(|{T}_n {n}| state)'
def ex(v,hi,lo):return f'((_ extract {hi} {lo}) {v})'
def bit(v,n):return f'(= {ex(v,n,n)} #b1)'
def eq(a,b):return f'(= {a} {b})'
def And(*xs):return '(and '+' '.join(xs)+')'
def Or(*xs):return '(or '+' '.join(xs)+')'
def Not(x):return '(not '+x+')'
def implies(a,b):return '(=> '+a+' '+b+')'
def q(i):return sig(f'dut.q[{i}]')
def d(i):return ex(sig('dut.d'),(2-i)*1349-1,(1-i)*1349)
def hq(p):return sig(f'dut.hold_q[{p}]')
def hd(p):return ex(sig('dut.hold_d'),(5-p)*812-1,(4-p)*812)
def response(p):return ex(sig('response'),(5-p)*531-1,(4-p)*531)
def ev(v):return bit(v,1348)
def et(v):return ex(v,1344,1281)
def er(v,a):return bit(v,915+a)
def eo(v,a):return ex(v,786+64*a,723+64*a)
def es(v,a):return ex(v,594+64*a,531+64*a)
def hv(v):return bit(v,811)
def ht(v):return ex(v,810,747)
def compatible(p,e):
 kind=ex(e,1083,1081)
 return Or(eq(kind,'#b000'),eq(kind,'#b011')) if p<2 else eq(kind,'#b'+format(p-1 if p<4 else 4,'03b'))
def clauses():
 out={}
 for i in range(2):
  for j in range(2):
   old,new=q(i),d(j);survives=And(ev(old),ev(new),eq(et(old),et(new)))
   for a in range(3):
    name=f'operand-{i}-{j}-{a}'
    out[name+'-retained']=implies(And(survives,er(old,a)),And(er(new,a),eq(eo(old,a),eo(new,a))))
    matches=[]
    for r in range(5):
     v=response(r)
     matches.append(And(bit(v,530),bit(sig('result_ready'),r),eq(ex(v,529,466),es(old,a)),eq(ex(v,465,402),eo(new,a))))
    out[name+'-delivered']=implies(And(survives,Not(er(old,a)),er(new,a)),Or(*matches))
 for p in range(5):
  old,new=hq(p),hd(p)
  survives=Or(*(And(ev(d(i)),eq(et(d(i)),ht(old))) for i in range(2)))
  same=And(hv(old),eq(ht(old),ht(new)))
  out[f'hold-{p}-stalled']=implies(And(hv(old),Not(bit(sig('unit_ready'),p)),survives),eq(new,old))
  out[f'hold-{p}-same']=implies(And(hv(new),same),eq(new,old))
  matches=[]
  for i in range(2):
   v=d(i);checks=[ev(v),eq(et(v),ht(new)),eq(ex(v,1280,918),ex(new,746,384)),eq(ex(v,914,723),ex(new,383,192)),eq(ex(v,722,531),ex(new,191,0)),compatible(p,v)]
   if p==4:checks.append(sig('dut.head_d') if i else Not(sig('dut.head_d')))
   matches.append(And(*checks))
  out[f'hold-{p}-new']=implies(And(hv(new),Not(same)),Or(*matches))
 return out

def names():return list(clauses())+['operands-equivalence','holds-equivalence']
def predicate(name):
 cs=clauses()
 if name=='operands-equivalence':predicate=eq(And(*(v for k,v in cs.items() if k.startswith('operand-'))),Not(sig('bad_operands')))
 elif name=='holds-equivalence':predicate=eq(And(*(v for k,v in cs.items() if k.startswith('hold-'))),sig('safe_holds'))
 else:predicate=cs[name]
 return predicate
def project(name):
 raw=gzip.decompress(SOURCE.read_bytes()).decode()
 pattern=r'^\(define-fun \|'+T+r'_a 0\|[^\n]*$'
 replacement=f'(define-fun |{T}_a 0| ((state |{T}_s|)) Bool {predicate(name)}) ; exact source predicate partition'
 modified,n=re.subn(pattern,lambda m:replacement,raw,flags=re.M)
 if n!=1:raise ValueError('Production model no longer has one asserted observer predicate')
 return modified
