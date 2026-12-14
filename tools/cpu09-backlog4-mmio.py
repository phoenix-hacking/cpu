#!/usr/bin/env python3
"""Count irreversible device requests, including read side effects, on real CPU9."""
from __future__ import annotations
import argparse,importlib.util,json,re
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve();BASE='cores/cpu09/verification/backlog4'
def module(name,path):
 s=importlib.util.spec_from_file_location(name,ROOT/path);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
core=module('core','tools/cpu08-10-backlog4-core.py');a=core.a
BENCH=BASE+'/cpu09_backlog4_mmio_tb.sv'
def generated():
 s=(ROOT/BASE/'cpu09_backlog4_core_tb.sv').read_text().replace('module cpu09_backlog4_core_tb;','module cpu09_backlog4_mmio_tb;')
 s=s.replace('int trace_index,performance_cells;', 'int case_device,case_data_sequence;int trace_index,performance_cells;')
 s=s.replace('case_events=0;case_serial=0;', 'case_device=0;case_data_sequence=0;case_events=0;case_serial=0;')
 s=s.replace('if(!request.instruction)begin','''if(!request.instruction)begin
          if(which=="memory"&&(request.addr==target_addr||request.addr==target_addr+8))begin
            require(case_data_sequence<2,"B4_MMIO_NO_DUPLICATE_MEMORY");
            require(request.kind==(case_data_sequence==0?MEM_WRITE:MEM_READ),"B4_MMIO_STORE_BEFORE_LOAD");
            case_data_sequence++;
          end
          if(which=="memory"&&request.addr==64'h10000000)begin
            require(case_data_sequence==2,"B4_MMIO_SAFE_BOUNDARY");case_device++;
          end''')
 s=s.replace('run_program();require(case_memory==(squash!=0?0:(alias_kind!=0?2:1)),','''run_program();
      require(case_device==((squash==0&&mmio!=0)?1:0)&&case_data_sequence==(squash==0?2:0),"B4_MMIO_EXACT_EFFECTS");
      $display("CPU09_BACKLOG4_DEVICE_CELL key=%s memory_sequence=%0d device_effects=%0d",current,case_data_sequence,case_device);
      require(case_memory==(squash!=0?0:(alias_kind!=0?2:1)),''')
 return s

def sources():return core.sources(9)[:-1]+[BENCH]
def snap():
 if (ROOT/BENCH).read_text()!=generated():raise ValueError('device observer transformation changed')
 return a.snapshot(sources()+[a.rel(SELF),'tools/cpu08-10-backlog4-core.py','tools/cpu07-10-backlog4-support.py',BASE+'/cpu09_backlog4_core_tb.sv','cores/cpu09/verification/sources.json']+[a.rel(p) for p in (ROOT/'cores/cpu09/verification/vectors/fp').glob('*') if p.is_file()])
def parse(text,code):
 observed=core.parse(9,text,code,'memory');rows=re.findall(r'^CPU09_BACKLOG4_DEVICE_CELL key=(\S+) memory_sequence=(\d+) device_effects=(\d+)$',text,re.M)
 if len(rows)!=96 or {r[0] for r in rows}!=core.expected(9):raise ValueError('missing device effect matrix')
 for row in rows:
  key={k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',row[0])}
  if int(row[1])!=(2 if key['squash']==0 else 0) or int(row[2])!=int(key['squash']==0 and key['mmio']!=0):raise ValueError('wrong irreversible request count')
 observed['device_witnesses']=[list(v) for v in rows];return observed

def run(args):
 (ROOT/BENCH).write_text(generated());out=ROOT/BASE/'mmio';out.mkdir(parents=True,exist_ok=True);b=a.build(9,'mmio',sources(),'cpu09_backlog4_mmio_tb',BASE,args.verilator,args.jobs,snap(),out)
 row,text=a.run_one(b,['+CASE=memory'],out,'baseline');row['observed']=parse(text,row['exit_code']);a.write(out/'results.json',{'schema_version':1,'cpu':9,'build':b,'run':row});check()
def check():
 r=json.loads((ROOT/BASE/'mmio/results.json').read_text());b=r['build']
 if b['sources']!=sources() or b['top']!='cpu09_backlog4_mmio_tb' or b['name']!='mmio' or b['include']!=BASE or b['parameters']:raise ValueError('noncanonical device compilation')
 a.check_build(b,snap());row=r['run'];text=a.check_run(row,b,['+CASE=memory'])
 if parse(text,row['exit_code'])!=row['observed']:raise ValueError('device witness differs from raw execution')
 print('PASS CPU9 backlog4 device requests:96 cells; actual store-before-load order; exact MMIO read/write side-effect counts and zero squashed effects',flush=True)
def main():
 p=argparse.ArgumentParser();p.add_argument('action',choices=['run','check']);p.add_argument('--jobs',type=int,default=1);p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));args=p.parse_args();run(args) if args.action=='run' else check()
if __name__=='__main__':main()
