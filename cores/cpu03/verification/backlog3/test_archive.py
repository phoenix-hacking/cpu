#!/usr/bin/env python3
"""Reject incomplete, unrelated or stale CPU3 FENCE.I evidence."""
import copy,importlib.util
from pathlib import Path
HERE=Path(__file__).resolve().parent;s=importlib.util.spec_from_file_location('cpu03_b3',HERE/'run.py');M=importlib.util.module_from_spec(s);s.loader.exec_module(M)
def rejected(fn):
    try:fn()
    except (ValueError,KeyError,TypeError,IndexError):return 1
    raise AssertionError('damaged CPU3 evidence accepted')
def main():
    r=M.check();text=(HERE/'positive.log').read_text();line=next(l for l in text.splitlines() if l.startswith('CPU03_B3_CELL'));n=0
    for t in [text.replace(line+'\n','',1),text+'\n'+line,text.replace(line,line.replace('hits=1','hits=0')),text.replace('compared=414','compared=413'),text.replace('new=1','new=0',1),text.replace('representation=0','representation=9',1),text+'\n%Error: unrelated\n']:
        n+=rejected(lambda:M.parse(t))
    for name,mode,args,marker in M.PLAN:
        if not marker:continue
        t=(HERE/(name+'.log')).read_text()
        for bad in [t.replace(': '+marker,': unrelated mentioning '+marker),t+'\n%Error: unrelated\n',t+'\nCPU03_B3_PASS cells=18 compared=414\n']:
            n+=rejected(lambda:M.E.negative(bad,1,marker))
    variants=[]
    for field,value in [('status','fail'),('cpu',2),('defined',1),('requirements',[]),('source_hashes',{})]:
        d=copy.deepcopy(r);d[field]=value;variants.append(d)
    d=copy.deepcopy(r);d['builds'][0]['command'][d['builds'][0]['command'].index('--top-module')+1]='wrong';variants.append(d)
    d=copy.deepcopy(r);d['runs'][0]['build_fingerprint']='0'*64;variants.append(d)
    d=copy.deepcopy(r);d['cells'].pop(next(iter(d['cells'])));variants.append(d)
    for d in variants:n+=rejected(lambda:M.check(d))
    print(f'PASS CPU03 backlog3: {n} damaged archive/control variants rejected')
if __name__=='__main__':main()
