#!/usr/bin/env python3
"""Proof-preserving CPU9 SMT arithmetic normalization and exact partitions.

The source model is immutable. Each modulo replacement needs a separate
actual-model operand-range proof and the full-width arithmetic theorem. Predicate
partitions are extracted from the elaborated one-bit accumulator expressions;
their complete conjunction is also proved equal to the source observer.
"""
from functools import lru_cache
from pathlib import Path
import gzip,re

ROOT=Path(__file__).resolve().parents[1]
SOURCE=ROOT/'cores/cpu09/verification/backlog7/formal/step.smt2.gz'
T='cpu09_backlog7_properties'
REM=re.compile(r'\((bvurem|bvsrem) (\(\|[^|]+\| state\)) #b00000000000000000000000000000101\)')

def sig(n):return f'(|{T}_n {n}| state)'
def And(xs):return '(and '+' '.join(xs)+')' if xs else 'true'
def eq(a,b):return f'(= {a} {b})'
def source():return gzip.decompress(SOURCE.read_bytes()).decode()
def operands():
    matches=REM.findall(source())
    if len(matches)!=6 or [x[0] for x in matches]!=['bvurem']*5+['bvsrem']:
        raise ValueError('Production remainder inventory changed')
    return matches
def normalized():
    operands()
    return REM.sub(lambda m:'(concat #b'+'0'*28+' (bvurem ((_ extract 3 0) '+m[2]+') #b0101))',source())
def replace_assert(raw,predicate):
    pattern=r'^\(define-fun \|'+T+r'_a 0\|[^\n]*$'
    replacement=f'(define-fun |{T}_a 0| ((state |{T}_s|)) Bool {predicate}) ; exact source observer projection'
    changed,n=re.subn(pattern,lambda m:replacement,raw,flags=re.M)
    if n!=1:raise ValueError('Expected sole source assertion')
    return changed
def bound(index):return replace_assert(source(),eq('((_ extract 31 4) '+operands()[index][1]+')','#b'+'0'*28))
def algebra():
    # Stronger than the reachable operand domain: all sixteen nonnegative4-bit
    # values. Both signed and unsigned32-bit remainders are covered explicitly.
    x='(concat #b'+'0'*28+' x)';small='(concat #b'+'0'*28+' (bvurem x #b0101))'
    return '(set-logic QF_BV)\n(declare-fun x () (_ BitVec 4))\n(assert (not '+And([eq('('+op+' '+x+' #b00000000000000000000000000000101)',small) for op in ['bvurem','bvsrem']])+'))\n(check-sat)\n'

def parse(line):
    tokens=re.findall(r'\|[^|]*\||[()]|[^()\s]+',line.split(' ;',1)[0]);stack=[];root=None
    for token in tokens:
        if token=='(':
            child=[]
            if stack:stack[-1].append(child)
            else:root=child
            stack.append(child)
        elif token==')':stack.pop()
        else:stack[-1].append(token)
    if stack:raise ValueError('Malformed SMT expression')
    def freeze(x):return tuple(map(freeze,x)) if isinstance(x,list) else x
    return freeze(root)
def text(e):return '('+' '.join(map(text,e))+')' if isinstance(e,tuple) else e
@lru_cache(None)
def functions():
    out={}
    for line in source().splitlines():
        if line.startswith('(define-fun |'+T+'#') or line.startswith('(define-fun |'+T+'_n '):
            p=parse(line);out[p[1]]=(p[3],p[4])
    return out
def call(e):return isinstance(e,tuple) and len(e)==2 and e[1]=='state' and isinstance(e[0],str) and e[0] in functions()
def width(e):
    if isinstance(e,str) and e.startswith('#b'):return len(e)-2
    if isinstance(e,tuple) and e[0]=='ite':return width(e[2]) if width(e[2])==width(e[3]) else None
    if isinstance(e,tuple) and isinstance(e[0],tuple) and e[0][:2]==('_','extract'):return int(e[0][2])-int(e[0][3])+1
    if call(e):
        sort=functions()[e[0]][0]
        return int(sort[2]) if isinstance(sort,tuple) and sort[:2]==('_','BitVec') else None
    return None
def guarded(condition,leaf):
    # Canonicalize only implication guards. Repeated guards are idempotent;
    # contradictory guards make that clause vacuous. The complete independent
    # equivalence theorem still checks every such simplification.
    guards=[condition];body=parse(leaf) if leaf.startswith('(') else leaf
    while isinstance(body,tuple) and body[0]=='=>':
        premise=body[1]
        guards.extend(map(text,premise[1:]) if isinstance(premise,tuple) and premise[0]=='and' else [text(premise)])
        body=body[2]
    guards=sorted(set(g for g in guards if g!='true'))
    if body=='true' or 'false' in guards or any('(not '+g+')' in guards for g in guards):return None
    return text(body) if not guards else '(=> '+And(guards)+' '+text(body)+')'
@lru_cache(None)
def conjuncts(e):
    """Return a conjunction exactly equivalent to this Boolean/one-bit node.

    Only one-bit AND/conditional accumulators are split. Ordinary Boolean
    expressions remain opaque leaves. Common conditional-branch factors are
    retained once; differing factors receive the corresponding branch guard.
    The equivalence solver independently checks this mechanical decomposition.
    """
    if e in ['true','#b1']:return ()
    if e in ['false','#b0']:return ('false',)
    if call(e):
        sort,body=functions()[e[0]]
        if sort==('_','BitVec','1'):return conjuncts(body)
        if sort=='Bool' and isinstance(body,tuple) and body[0]=='=' and body[2]=='#b1':
            operand=body[1]
            if isinstance(operand,tuple) and operand[0]==('_','extract','0','0') and width(operand[1])==1:
                return conjuncts(operand[1])
        return (text(e),)
    if isinstance(e,tuple) and e[0]=='bvand':return tuple(dict.fromkeys(conjuncts(e[1])+conjuncts(e[2])))
    if isinstance(e,tuple) and e[0]=='ite':
        if e[2]=='#b1' and e[3]=='#b0':return (text(e[1]),)
        yes,no=conjuncts(e[2]),conjuncts(e[3]);common=[x for x in yes if x in no];condition=text(e[1])
        extra=[guarded(condition,x) for x in yes if x not in common]+[guarded('(not '+condition+')',x) for x in no if x not in common]
        return tuple(dict.fromkeys(common+[x for x in extra if x is not None]))
    if isinstance(e,tuple) and isinstance(e[0],tuple) and e[0]==('_','extract','0','0') and width(e[1])==1:return conjuncts(e[1])
    return (eq(text(e),'#b1'),)

TARGETS={
 'held-payload':('next_checks',15),
 'retained':('operands_retained',None),
 'delivered':('operands_delivered',None),
 'architecture':('architectural_effects',None),
 'identity':('stable_identity',None),
 'holds':('safe_holds',None),
 'birth':('safe_birth',None)}
def target(group):
    name,index=TARGETS[group]
    return sig(name) if index is None else eq(f'((_ extract {index} {index}) {sig(name)})','#b1')
def operand_leaves(group):
    # Packed widths are the full source types:1349-bit ROB entry,531-bit
    # response,64-bit identity/value. The source-predicate equivalence theorem
    # checks the offsets and complete Cartesian product independently.
    def ex(x,hi,lo):return f'((_ extract {hi} {lo}) {x})'
    def bit(x,n):return eq(ex(x,n,n),'#b1')
    def token(x):return ex(x,1344,1281)
    def value(x,a):return ex(x,786+64*a,723+64*a)
    out=[]
    for i in range(2):
        old=sig(f'dut.rob_q[{i}]')
        for j in range(2):
            new=ex(sig('dut.rob_d'),(2-j)*1349-1,(1-j)*1349)
            survives=And([bit(old,1348),bit(new,1348),eq(token(old),token(new))])
            for a in range(3):
                if group=='retained':
                    out.append('(=> '+And([survives,bit(old,915+a)])+' '+And([bit(new,915+a),eq(value(old,a),value(new,a))])+')')
                else:
                    matches=[]
                    for p in range(5):
                        response=ex(sig('response'),(5-p)*531-1,(4-p)*531)
                        matches.append(And([bit(response,530),bit(sig('result_ready'),p),'(not '+bit(response,332)+')',eq(ex(response,529,466),ex(old,594+64*a,531+64*a)),eq(ex(response,465,402),value(new,a))]))
                    out.append('(=> '+And([survives,'(not '+bit(old,915+a)+')',bit(new,915+a)])+' (or '+' '.join(matches)+'))')
    return tuple(out)
def leaves(group):
    if group in ['retained','delivered']:return operand_leaves(group)
    name,index=TARGETS[group];expression=(f'|{T}_n {name}|','state')
    if index is not None:
        expression=functions()[expression[0]][1]
        # The source emits a21-bit concat of checks, high to low; frontend
        # common-expression sharing can combine neighboring bits in one node.
        bits=[]
        while isinstance(expression,tuple) and expression[0]=='concat':
            child=expression[1];n=width(child)
            if n is None:raise ValueError('Invariant bit layout changed')
            bits.extend([child] if n==1 else [(('_','extract',str(k),str(k)),child) for k in reversed(range(n))])
            expression=expression[2]
        n=width(expression)
        if n is None:raise ValueError('Invariant terminal layout changed')
        bits.extend([expression] if n==1 else [(('_','extract',str(k),str(k)),expression) for k in reversed(range(n))])
        if len(bits)!=21:raise ValueError('Invariant observer width changed')
        expression=bits[20-index]
    return conjuncts(expression)
def partition(group,index=None):
    parts=leaves(group)
    predicate=eq(And(parts),target(group)) if index is None else parts[index]
    return replace_assert(normalized(),predicate)
