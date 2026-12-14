#!/usr/bin/env python3
"""Ensure incomplete/stale CPU1 simulation and formal archives cannot pass."""
import copy,importlib.util
from pathlib import Path
HERE=Path(__file__).resolve().parent;s=importlib.util.spec_from_file_location('cpu01_b3',HERE/'run.py');M=importlib.util.module_from_spec(s);s.loader.exec_module(M)
def rejected(fn):
    try:fn()
    except (ValueError,KeyError,TypeError,IndexError):return 1
    raise AssertionError('damaged CPU1 evidence accepted')
def main():
    r=M.check();text=(HERE/'positive-fast.log').read_text();line=next(l for l in text.splitlines() if l.startswith('CPU01_B3_CELL'));n=0
    for t in [text.replace(line+'\n','',1),text+'\n'+line,text.replace(line,line.replace('hits=1','hits=0')),text.replace('compared=40560','compared=40559'),text.replace('taken=0','taken=1',1),text.replace('disagreement=0','disagreement=1',1),text.replace('accept=31','accept=32',1),text+'\n%Error: unrelated\n']:
        n+=rejected(lambda:M.parse(t,0))
    for name,mode,args,marker in M.PLAN:
        if not marker:continue
        t=(HERE/(name+'.log')).read_text()
        for bad in [t.replace(': '+marker,': unrelated mentioning '+marker),t+'\n%Error: unrelated\n',t+'\nCPU01_B3_PASS cells=8112 compared=40560 data=32 faults=864 delay=0\n']:
            n+=rejected(lambda:M.E.negative(bad,1,marker))
    for name in M.FORMAL_NAMES:
        t=(HERE/('proof-'+name+'.log')).read_text()
        marker='SAT solving finished - model found:' if name=='covers' else 'SAT proof finished - model found: FAIL!' if name.startswith('bad-') else 'Induction step proven: SUCCESS!'
        n+=rejected(lambda:M.formal_outcome(name,t.replace(marker,'incomplete',1)))
        n+=rejected(lambda:M.formal_outcome(name,t+'\nERROR: unrelated\n'))
    variants=[]
    for field,value in [('status','fail'),('cpu',2),('defined',1),('requirements',[]),('source_hashes',{}),('base_revision','0'*40)]:
        d=copy.deepcopy(r);d[field]=value;variants.append(d)
    d=copy.deepcopy(r);d['builds'][0]['command'][d['builds'][0]['command'].index('--top-module')+1]='wrong';variants.append(d)
    d=copy.deepcopy(r);d['runs'][0]['build_fingerprint']='0'*64;variants.append(d)
    d=copy.deepcopy(r);d['cells'].pop(next(iter(d['cells'])));variants.append(d)
    d=copy.deepcopy(r);d['formal'][0]['inputs_sha256']={};variants.append(d)
    d=copy.deepcopy(r);d['formal'][0]['command'][-1]='unrelated.ys';variants.append(d)
    for d in variants:n+=rejected(lambda:M.check(d))
    print(f'PASS CPU01 backlog3: {n} damaged archive/formal/control variants rejected')
if __name__=='__main__':main()
