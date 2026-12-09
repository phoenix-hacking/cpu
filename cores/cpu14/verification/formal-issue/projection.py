"""Strict SMT AST dependency projection for the unchanged autonomous cursor.

Only the two-register cycle/cursor cone is accepted. Every state equation is
copied from the same-case full model. Free inputs, partial state updates,
assumptions, duplicate definitions and unexpected dependencies fail closed.
"""
from __future__ import annotations
from dataclasses import dataclass
import re
import sys
sys.setrecursionlimit(max(sys.getrecursionlimit(),30000))
TOKENS=re.compile(r';[^\n]*|\|[^|]*\||"(?:""|[^"])*"|[()]|[^\s();]+')
TOP='cpu14_formal_issue'
CYCLE='|'+TOP+'_n cycle|'
CURSOR='|'+TOP+'_n dut.delivery.priority_q|'

@dataclass
class Form:
    ast: object
    raw: str

def parse(text):
    tokens=[m for m in TOKENS.finditer(text) if not m.group().startswith(';')]
    index=0
    def item():
        nonlocal index
        if index>=len(tokens):raise ValueError('truncated SMT expression')
        token=tokens[index].group();index+=1
        if token==')':raise ValueError('unexpected close parenthesis')
        if token!='(':return token
        result=[]
        while index<len(tokens) and tokens[index].group()!=')':result.append(item())
        if index==len(tokens):raise ValueError('unclosed SMT expression')
        index+=1
        return result
    forms=[]
    while index<len(tokens):
        start=tokens[index].start();ast=item();end=tokens[index-1].end()
        if not isinstance(ast,list) or not ast:raise ValueError('top-level atom')
        forms.append(Form(ast,text[start:end]))
    return forms

def emit(ast):
    return '('+' '.join(emit(x) for x in ast)+')' if isinstance(ast,list) else ast

def symbols(ast):
    if isinstance(ast,str):return {ast} if ast.startswith('|') else set()
    out=set()
    for child in ast:out.update(symbols(child))
    return out

def conjuncts(ast):
    return ast[1:] if isinstance(ast,list) and ast and ast[0]=='and' else [ast]

def project(text):
    forms=parse(text);definitions={}
    for form in forms:
        ast=form.ast
        if ast[0] not in ('declare-sort','declare-fun','define-fun'):
            raise ValueError('unexpected full-model command '+ast[0])
        if ast[1] in definitions:raise ValueError('duplicate SMT definition')
        definitions[ast[1]]=form
    state='|'+TOP+'_s|';init='|'+TOP+'_i|';transition='|'+TOP+'_t|'
    for name in (CYCLE,CURSOR,init,transition,'|'+TOP+'_u|','|'+TOP+'_h|'):
        if name not in definitions:raise ValueError('missing model function '+name)
    if definitions['|'+TOP+'_u|'].ast[-1] not in ('true',['and']):
        raise ValueError('projection rejects source assumptions')
    if definitions['|'+TOP+'_h|'].ast[-1] not in ('true',['and']):
        raise ValueError('projection rejects unflattened hierarchy constraints')
    targets={};transitions={};initials={}
    for visible,width in ((CYCLE,6),(CURSOR,32)):
        definition=definitions[visible].ast
        if definition[:1]!=['define-fun'] or definition[-2]!=['_','BitVec',str(width)]:
            raise ValueError('visible cursor/cycle type changed')
        body=definition[-1]
        if not isinstance(body,list) or len(body)!=2 or body[1]!='state':
            raise ValueError('visible cursor/cycle is not a complete register alias')
        register=body[0]
        if register not in definitions or definitions[register].ast[0]!='declare-fun':
            raise ValueError('missing independent cursor/cycle register')
        targets[register]=(visible,width)
    if len(targets)!=2:raise ValueError('cursor and cycle alias the same register')
    for clause in conjuncts(definitions[transition].ast[-1]):
        if not isinstance(clause,list) or len(clause)!=3 or clause[0]!='=':
            raise ValueError('unsupported full-model transition clause')
        found=[]
        for side in clause[1:]:
            if isinstance(side,list) and len(side)==2 and side[1]=='next_state' and side[0] in targets:
                found.append(side[0])
        if found:
            if len(found)!=1 or found[0] in transitions:raise ValueError('ambiguous cursor next-state equation')
            transitions[found[0]]=clause
    for clause in conjuncts(definitions[init].ast[-1]):
        found=symbols(clause)&set(targets)
        if found:
            if len(found)!=1:raise ValueError('coupled cursor initial condition')
            target=next(iter(found))
            if target in initials:raise ValueError('duplicate cursor initial condition')
            if not isinstance(clause,list) or len(clause)!=3 or clause[0]!='=':
                raise ValueError('unsupported cursor initial condition')
            initials[target]=clause
    if set(initials)!=set(targets) or set(transitions)!=set(targets):
        raise ValueError('cursor/cycle initial or next-state equation omitted')
    required={CYCLE,CURSOR}
    for clause in list(initials.values())+list(transitions.values()):required.update(symbols(clause))
    pending=list(required)
    while pending:
        name=pending.pop()
        if name==state:continue
        if name not in definitions:raise ValueError('undefined dependency '+name)
        form=definitions[name].ast
        if form[0]=='declare-fun' and name not in targets:
            raise ValueError('cursor depends on a free input or unrelated register '+name)
        if form[0]=='define-fun':
            for child in symbols(form[-1])-required:
                required.add(child);pending.append(child)
    required.discard(state)
    output=['; Exact same-case source-model cursor dependency projection',
            '; yosys-smt2-module '+TOP,definitions[state].raw,
            definitions['|'+TOP+'_is|'].raw]
    for form in forms:
        if form.ast[1] in required:output.append(form.raw)
    for visible,width in ((CYCLE,6),(CURSOR,32)):
        name=visible[len('|'+TOP+'_n '):-1]
        output.extend(['; yosys-smt2-register '+name+' '+str(width),'; yosys-smt2-wire '+name+' '+str(width)])
    for suffix in ('a','u','h'):
        output.append('(define-fun |'+TOP+'_'+suffix+'| ((state '+state+')) Bool true)')
    for name,mapping in ((init,initials),(transition,transitions)):
        declaration=definitions[name].ast[:-1]
        output.append(emit(declaration+[['and']+[mapping[t] for t in targets]]))
    output.extend(['; yosys-smt2-topmod '+TOP,'; end of exact cursor projection'])
    return '\n'.join(output)+'\n',{'registers':{v[0]:{'symbol':k,'width':v[1]} for k,v in targets.items()},
            'dependencies':sorted(required),'initial':{k:emit(v) for k,v in initials.items()},
            'transition':{k:emit(v) for k,v in transitions.items()},'assumptions':0}

def cursor_value(step):
    return 0 if step==0 else (step-1)%6

def constraints(kind,corrupt=False):
    if kind not in ('assert','assume'):raise ValueError('unexpected constraint kind')
    lines=[]
    for step in range(32):
        value=cursor_value(step)+(1 if corrupt and step==17 else 0)
        lines.extend(['state '+str(step),kind+' (and (= [cycle] (_ bv'+str(step)+' 6)) (= [dut.delivery.priority_q] (_ bv'+str(value)+' 32)))'])
    return '\n'.join(lines)+'\n'
