#!/usr/bin/env python3
"""Exhaustive one-step induction for the restricted, checked RTL subset used by this barrier."""
import argparse
import hashlib
import itertools
import re
import sys
from pathlib import Path

OUTS = {
    'gate':1, 'fabric_req_valid_o':2, 'hart_req_ready_o':2, 'accepted':2,
    'returned':2, 'externally_idle_o':1, 'recycle_ack_o':2
}
INPUT_NAMES = ('live_q', 'board_live_q','recycle_request_i','hart_req_valid_i',
               'hart_rsp_ready_i','fabric_req_ready_i','fabric_rsp_valid_i',
               'board_req_fire_i','board_rsp_fire_i','board_rsp_valid_i')
WIDTHS = dict(zip(INPUT_NAMES,(2,1,2,2,2,2,2,1,1,1),strict=True))
WIDTHS.update(OUTS)
LEX = re.compile(r'\s*(\|\||&&|==|[(){}!~|&]|[0-9]+|[a-zA-Z_]\w*)')
PRECEDENCE = {'||':1,'&&':2,'|':3,'&':4,'==':5}

def require(test, message):
    if not test:
        raise ValueError(message)

def parse(expr):
    tokens=[m[1] for m in LEX.finditer(expr)]
    require(''.join(tokens)==''.join(expr.split()),f'Unsupported RTL tokens in {expr}')
    i=0
    def pop():
        nonlocal i
        require(i < len(tokens),'unexpected EOF')
        x=tokens[i];i+=1;return x
    def expect(s):
        require(pop()==s,f'Missing {s}')
    def value():
        x=pop()
        if x in ('!','~','|'):
            return x,'unary',value()
        if x=='(':
            a=binary(1);expect(')');return a
        if x=='{':
            n=int(pop());expect('{');a=binary(1);expect('}');expect('}')
            return 'repeat',n,a
        if x.isdigit():
            return ('constant',int(x))
        require(x in WIDTHS,f'Unresolved {x}')
        return ('var',x)
    def binary(floor):
        nonlocal i
        lhs=value()
        while i<len(tokens) and PRECEDENCE.get(tokens[i],0)>=floor:
            token=pop()
            rhs=binary(PRECEDENCE[token]+1)
            lhs=token,lhs,rhs
        return lhs
    a=binary(1);require(i==len(tokens),'unparsed RTL suffix')
    return a

def eval_expr(a, env):
    k=a[0]
    if k=='var': return env[a[1]],WIDTHS[a[1]]
    if k=='constant': return a[1],32
    if k=='repeat':
        v,w=eval_expr(a[2],env); val=0
        for i in range(a[1]): val=(val<<w)|v
        return val,w*a[1]
    if a[1]=='unary':
        v,w=eval_expr(a[2],env)
        if k=='!':return int(not v),1
        if k=='|':return int(bool(v)),1
        if k=='~':return v^((1<<w)-1),w
    x,w=eval_expr(a[1],env);y,z=eval_expr(a[2],env)
    if k=='||':return int(bool(x or y)),1
    if k=='&&':return int(bool(x and y)),1
    if k=='==':return int(x==y),1
    if k=='|':return x|y,max(w,z)
    if k=='&':return x&y,max(w,z)
    raise ValueError(k)

def verify(source, mutation=None):
    text=source.read_text()
    require(hashlib.sha256(source.read_bytes()).hexdigest()=="69f4a149439bf94fd5530f65994e45a2063fc04c73efbc8b2356f22afd8f893b", "unexpected base RTL identity")
    if mutation=='ignore_board_response':
        match='!board_live_q && !board_rsp_valid_i'
        require(text.count(match)==1,'ambiguous negative anchor')
        text=text.replace(match,'!board_live_q',1)
    if mutation=='omit_admission_fence':
        match='hart_req_valid_i & {2{!gate}}'
        require(text.count(match)==1,'ambiguous negative anchor')
        text=text.replace(match,'hart_req_valid_i',1)
    text=re.sub(r'//[^\n]*','',text)
    combinational=re.findall(r'assign\s+(\w+)\s*=\s*([^;]+);',text)
    require(list(OUTS)==[k for k,_ in combinational],'changed combinational inventory or order')
    require(re.search(r'if\s*\(!rst_ni\)\s*begin\s*live_q\s*<=\s*\x270;\s*board_live_q\s*<=\s*0;',text),
            'changed real reset semantics')
    updates=re.findall(r'(live_q|board_live_q)\s*<=\s*([^;]+);',text)
    require([k for k,_ in updates]==['live_q','board_live_q','live_q','board_live_q'],'changed state assignment inventory')
    program=[(k,parse(v)) for k,v in combinational]; nexts=[(k,parse(v)) for k,v in updates[2:]]
    counts=dict(vectors=0,admissible=0,ack=0,simultaneous_ack=0)
    for x in itertools.product(*(range(1<<WIDTHS[k]) for k in INPUT_NAMES)):
        counts['vectors']+=1
        e=dict(zip(INPUT_NAMES,x,strict=True))
        live,board,req,hv,rr,fr,fv,breq,brsp,bvalid=x
        if live==3:continue # inductive invariant: fabric has one active hart at a time
        for k,a in program:e[k]=eval_expr(a,e)[0]&((1<<WIDTHS[k])-1)
        accepted=e['accepted']; returned=e['returned']; ack=e['recycle_ack_o']
        # Interface contract is the same serialized, no-duplicate fabric as the RTL monitor.
        if accepted==3 or accepted&live or returned&~live or (breq and board) or (brsp and not board):
            continue
        counts['admissible']+=1
        if req and e['fabric_req_valid_o']:raise AssertionError('gated-request leak',x)
        if req and e['hart_req_ready_o']:raise AssertionError('gated-core-ready leak',x)
        if ack&~req:raise AssertionError('unsolicited certification',x)
        new={k:eval_expr(a,e)[0]&((1<<WIDTHS[k])-1) for k,a in nexts}
        if ack:
            counts['ack']+=1
            if ack==3:counts['simultaneous_ack']+=1
            if live or board or accepted or returned or fv or breq or brsp or bvalid or any(new.values()):
                raise AssertionError('acknowledgment while transaction or response still outstanding',x)
        # Per-hart serialized provider cannot start a second owner while one is active.
        if live and accepted:continue
        if new['live_q']==3:raise AssertionError('one-owner invariant',x)
        if board and not brsp and not new['board_live_q']:raise AssertionError('forgot outstanding board request',x)
    require(counts['ack']>0 and counts['simultaneous_ack']>0,'vacuous certification result')
    return counts

if __name__=='__main__':
    cli=argparse.ArgumentParser()
    cli.add_argument('source',type=Path)
    cli.add_argument('--expect-negative',choices=['ignore_board_response','omit_admission_fence'])
    ns=cli.parse_args()
    try:
        result=verify(ns.source,ns.expect_negative)
    except AssertionError as e:
        if ns.expect_negative is not None:
            expected={'ignore_board_response':'acknowledgment while transaction or response still outstanding',
                      'omit_admission_fence':'gated-request leak'}
            require(e.args[0]==expected[ns.expect_negative],'wrong negative')
            print('EXPECTED_NEGATIVE',ns.expect_negative,e)
            sys.exit(0)
        raise
    require(ns.expect_negative is None,'negative unexpectedly passed')
    print('CHECKED_EPOCH_INDUCTION',result,hashlib.sha256(ns.source.read_bytes()).hexdigest())
