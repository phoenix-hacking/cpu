#!/usr/bin/env python3
"""Exact birth/identity partitions of CPU8's unchanged source-derived model."""
from pathlib import Path
import gzip,importlib.util,re
ROOT=Path(__file__).resolve().parents[1]
s=importlib.util.spec_from_file_location('cpu08_prior_partitions',ROOT/'tools/cpu08-backlog7-project.py');prior=importlib.util.module_from_spec(s);s.loader.exec_module(prior)
SOURCE=prior.SOURCE;T=prior.T
sig,ex,bit,eq,And,Or,Not,implies=prior.sig,prior.ex,prior.bit,prior.eq,prior.And,prior.Or,prior.Not,prior.implies
q,d,ev,et,er,eo,es=prior.q,prior.d,prior.ev,prior.et,prior.er,prior.eo,prior.es
ZERO='#x0000000000000000'
def ite(c,a,b):return f'(ite {c} {a} {b})'
def reg(v,a):return ex(v,1064+5*a,1060+5*a)
def rf(name,index):
 value=ex(sig(name),63,0)
 for r in range(30,-1,-1):value=ite(eq(index,'#b'+format(r,'05b')),ex(sig(name),2047-64*r,1984-64*r),value)
 return value

def clauses():
 out={}
 for i in range(2):
  entry=d(i);born=And(ev(entry),f'(bvuge {et(entry)} {sig("dut.token_q")})')
  for a in range(3):
   used=bit(entry,1078+a);fp=bit(entry,1075+a);source=reg(entry,a)
   tag=ZERO;ready='true';value=ite(fp,rf('dut.f_d',source),ite(Not(eq(source,'#b00000')),rf('dut.x_d',source),ZERO))
   for j in range(2):
    writer=d(j);done=bit(writer,1345)
    matches=And(ev(writer),f'(bvult {et(writer)} {et(entry)})',bit(writer,1059),eq(bit(writer,1058),fp),eq(ex(writer,1057,1053),source),Or(bit(writer,1058),Not(eq(ex(writer,1057,1053),'#b00000'))))
    tag=ite(matches,et(writer),tag);ready=ite(matches,done,ready)
    value=ite(And(matches,done),ex(writer,465,402),value)
   tag=ite(used,tag,ZERO);ready=ite(used,ready,'true');value=ite(used,value,ZERO)
   out[f'birth-{i}-{a}']=implies(born,And(eq(es(entry,a),tag),eq(er(entry,a),ready),implies(ready,eq(eo(entry,a),value))))
 for i in range(2):
  for j in range(2):
   old,new=q(i),d(j);survives=And(ev(old),ev(new),eq(et(old),et(new)))
   out[f'identity-{i}-{j}']=implies(survives,And(eq(ex(old,1280,918),ex(new,1280,918)),eq(ex(old,722,531),ex(new,722,531)),*(implies(bit(old,b),bit(new,b)) for b in [1347,1346,1345])))
 return out

def names():return list(clauses())+['birth-equivalence','identity-equivalence']
def predicate(name):
 cs=clauses()
 if name=='birth-equivalence':return eq(And(*(v for k,v in cs.items() if k.startswith('birth-'))),sig('safe_birth'))
 if name=='identity-equivalence':return eq(And(*(v for k,v in cs.items() if k.startswith('identity-'))),sig('stable_identity'))
 return cs[name]
def project(name):
 raw=gzip.decompress(SOURCE.read_bytes()).decode()
 pattern=r'^\(define-fun \|'+T+r'_a 0\|[^\n]*$'
 replacement=f'(define-fun |{T}_a 0| ((state |{T}_s|)) Bool {predicate(name)}) ; exact source birth/identity predicate partition'
 modified,n=re.subn(pattern,lambda m:replacement,raw,flags=re.M)
 if n!=1:raise ValueError('Production model no longer has one asserted observer predicate')
 return modified
