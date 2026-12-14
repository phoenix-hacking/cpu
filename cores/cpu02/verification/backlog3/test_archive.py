#!/usr/bin/env python3
"""Adversarial validation of the CPU2 third-batch evidence parser."""
import copy,importlib.util,json,re
from pathlib import Path
HERE=Path(__file__).resolve().parent
s=importlib.util.spec_from_file_location('cpu02_b3',HERE/'run.py');M=importlib.util.module_from_spec(s);s.loader.exec_module(M)
def rejected(fn):
    try:fn()
    except (ValueError,KeyError,TypeError,IndexError):return 1
    raise AssertionError('damaged archive accepted')
def main():
    r=M.check();text=(HERE/'positive.log').read_text();line=next(x for x in text.splitlines() if x.startswith('CPU02_B3_CELL '));n=0
    for damaged in [text.replace(line+'\n','',1),text+'\n'+line,text.replace('cells=444','cells=443'),text.replace('compared=12590','compared=1'),text.replace(line,line.replace('hits=1','hits=0')),text+'\n%Error: unrelated\n',text.replace('matrix=kill kind=0','matrix=kill kind=9',1),re.sub(r'(matrix=resource .*wbdrain=)1',r'\g<1>0',text,count=1)]:n+=rejected(lambda:M.parse(damaged))
    for name,mode,args,marker in M.PLAN:
        if not marker:continue
        t=(HERE/(name+'.log')).read_text()
        for damaged in [t.replace(': '+marker,': unrelated mentioning '+marker),t+'\n%Error: second error\n',t+'\nCPU02_B3_PASS cells=444 compared=12590\n']:
            n+=rejected(lambda:M.E.negative(damaged,1,marker))
    variants=[]
    for field,value in [('status','fail'),('cpu',3),('defined',1),('requirements',[]),('source_hashes',{})]:
        d=copy.deepcopy(r);d[field]=value;variants.append(d)
    d=copy.deepcopy(r);d['builds'][0]['command'][d['builds'][0]['command'].index('--top-module')+1]='other';variants.append(d)
    d=copy.deepcopy(r);d['builds'][0]['inputs_sha256'].pop(next(iter(d['builds'][0]['inputs_sha256'])));variants.append(d)
    d=copy.deepcopy(r);d['runs'][0]['binary_sha256']='0'*64;variants.append(d)
    d=copy.deepcopy(r);d['runs'][0]['command'].append('+UNDECLARED');variants.append(d)
    d=copy.deepcopy(r);d['cells'].pop(next(iter(d['cells'])));variants.append(d)
    for d in variants:n+=rejected(lambda:M.check(d))
    print(f'PASS CPU02 backlog3: {n} damaged archive/negative-control variants rejected')
if __name__=='__main__':main()
