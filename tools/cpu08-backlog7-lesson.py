#!/usr/bin/env python3
"""Run/check the exact CPU8 lesson prefix, completion hole and precise load fault."""
from __future__ import annotations
import argparse,copy,importlib.util,json,re
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve();OUT=ROOT/'cores/cpu08/verification/backlog7/lesson';TOP='cpu08_backlog7_lesson_trace'
spec=importlib.util.spec_from_file_location('cpu08_b7_lesson_support',ROOT/'tools/cpu07-10-backlog4-support.py');s=importlib.util.module_from_spec(spec);spec.loader.exec_module(s)
def sources():return ['cores/cpu08/rtl/cpu05_pkg.sv','cores/cpu08/rtl/cpu08_pkg.sv','cores/cpu08/rtl/cpu08_backend.sv','cores/cpu08/verification/backlog7/lesson_trace.sv']
def snapshot():return s.snapshot(sources()+[s.rel(SELF),'tools/cpu07-10-backlog4-support.py','cores/cpu08/verification/backlog7/README.md','cores/cpu08/README.md'])
def parse(text,code):
 s.positive(text,code)
 rows=re.findall(r'^CPU08_LESSON_RETIRE cycle=(\d+) order=(\d+) pc=([0-9a-f]+) rd=(\d+) value=(\d+) trap=(\d+) cause=(\d+)$',text,re.M)
 values=[{'cycle':int(c),'order':int(o),'pc':int(pc,16),'rd':int(rd),'value':int(v),'trap':int(t),'cause':int(cause)} for c,o,pc,rd,v,t,cause in rows]
 expected=[(0,0,6,84,0,0),(1,4,7,7,0,0),(2,8,9,7,0,0),(3,12,10,9,0,0),(4,16,12,0x90000000,0,0),(5,20,13,99,0,0),(6,32,5,12,0,0),(7,36,8,16,0,0),(8,40,11,0,1,13)]
 if [(v['order'],v['pc']-0x80000000,v['rd'],v['value'],v['trap'],v['cause']) for v in values]!=expected:raise ValueError('Lesson architectural retirement trace differs')
 completions=[tuple(map(int,v)) for v in re.findall(r'^CPU08_LESSON_COMPLETE cycle=(\d+) token=(\d+) value=(\d+) fault=(\d+)$',text,re.M)]
 if [v[1:] for v in completions]!=[(8,16,0),(10,1,0),(7,12,0),(9,0,1)] or not (completions[1][0]<completions[2][0]<values[6]['cycle']<=values[7]['cycle']<completions[3][0]<values[8]['cycle']):raise ValueError('No younger completion hole or ordered fault prefix')
 issues=[tuple(int(v,16) if i==3 else int(v) for i,v in enumerate(row)) for row in re.findall(r'^CPU08_LESSON_ISSUE cycle=(\d+) unit=(\d+) token=(\d+) pc=([0-9a-f]+)$',text,re.M)]
 if {(v[1],v[2],v[3]-0x80000000) for v in issues}!={(0,8,36),(2,7,32),(1,10,44),(4,9,40)}:raise ValueError('Wrong FU owner trace')
 if next(v[0] for v in issues if v[2]==9)<=values[7]['cycle']:raise ValueError('Serial load issued before older prefix')
 summaries=re.findall(r'^CPU08_LESSON_PASS (.+)$',text,re.M)
 if len(summaries)!=1:raise ValueError('Missing lesson completion')
 summary={k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',summaries[0])}
 if summary!={'allocations':10,'retirements':9,'writes':8,'completion_holes':6,'checks':1308,'x5':12,'x8':16,'x11':0,'x13':99,'cause':13}:raise ValueError('Missing exact handler state/checks')
 return {'retirements':values,'completions':completions,'issues':issues,'summary':summary}
def cells():return {'lesson/exact-decoded-instructions':4,'lesson/independent-checks':1308,'lesson/completion-hole-clocks':6,'lesson/older-prefix':2,'lesson/oldest-load-page-fault':1,'lesson/killed-younger-result':1,'lesson/head-only-serial-service':1}
def check(data=None,quiet=False):
 d=json.loads((OUT/'results.json').read_text()) if data is None else data;b=d['build']
 if d['cpu']!=8 or d['status']!='pass' or b['name']!='backlog7-lesson' or b['sources']!=sources() or b['top']!=TOP or b['include']!='cores/cpu08/verification/backlog7' or b['parameters']!=['-Wno-WIDTH']:raise ValueError('Wrong lesson build scope')
 s.check_build(b,snapshot());text=s.check_run(d['run'],b,[])
 if json.loads(json.dumps(parse(text,d['run']['exit_code'])))!=d['observed'] or d['cells']!=cells() or d['defined']!=len(cells()) or d['unhit']:raise ValueError('Changed lesson observation')
 if not quiet:print('PASS CPU8 lesson: six completion-hole cycles, ordered divide/add prefix, cause-13 load fault, x13 remains 99')
 return d
def run(a):
 OUT.mkdir(parents=True,exist_ok=True);b=s.build(8,'backlog7-lesson',sources(),TOP,'cores/cpu08/verification/backlog7',a.verilator,a.jobs,snapshot(),OUT,['-Wno-WIDTH'])
 r,text=s.run_one(b,[],OUT,'lesson');d={'schema_version':1,'cpu':8,'status':'pass','build':b,'run':r,'observed':parse(text,r['exit_code']),'cells':cells(),'defined':len(cells()),'unhit':[]};s.write(OUT/'results.json',d);check()
def self_test():
 d=check(quiet=True);bad=[]
 for key,val in [('status','open'),('observed',{}),('cells',{}),('defined',0),('unhit',['missing'])]:
  b=copy.deepcopy(d);b[key]=val;bad.append(b)
 for key,val in [('exit_code',42),('build_fingerprint','0'*64),('args',['wrong'])]:
  b=copy.deepcopy(d);b['run'][key]=val;bad.append(b)
 for b in bad:
  try:check(b,quiet=True)
  except (ValueError,KeyError,TypeError):pass
  else:raise ValueError('Damaged lesson record accepted')
 print('PASS CPU8 lesson damaged-record controls='+str(len(bad)))
if __name__=='__main__':
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('action',choices=['run','check','self-test']);p.add_argument('--jobs',type=int,default=1);p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));a=p.parse_args()
 if a.action=='run':run(a)
 elif a.action=='check':check()
 else:self_test()
