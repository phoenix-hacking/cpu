#!/usr/bin/env python3
"""Execute the CPU06 real-engine boot/offered/blocked/grant/sharing product."""
from __future__ import annotations
import argparse,copy,importlib.util,json,re,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('cpu06_b4_boot_support',ROOT/'tools/cpu06-backlog4.py')
base=importlib.util.module_from_spec(spec);spec.loader.exec_module(base)
OUT=base.OUT;SELF='tools/cpu06-backlog4-stress-boot.py'
base.TOPS['stress-boot']='cpu06_backlog4_stress_boot_tb'
BENCH=OUT/'cpu06_backlog4_stress_boot_tb.sv'

def adapter_source():
    text=(ROOT/'cores/cpu06/rtl/cpu06_core.sv').read_text()
    replacements=[('`timescale 1ns/1ps\n','`timescale 1ns/1ps\n/* verilator lint_off DECLFILENAME */\n'),
      ('module cpu06_core #(','module cpu06_backlog4_gated_core #('),
      ('  input logic clk_i,rst_ni,\n','  input logic clk_i,rst_ni,\n  input logic [2:0] request_allow_i,response_allow_i,\n'),
      ('.req_ready_i(req_ready[h])','.req_ready_i(req_ready[h]&&request_allow_i[h])'),
      ('.rsp_valid_i(rsp_valid[h])','.rsp_valid_i(rsp_valid[h]&&response_allow_i[h])'),
      ('.req_valid_i(req_valid)','.req_valid_i(req_valid&request_allow_i[1:0])'),
      ('.rsp_ready_i(rsp_ready)','.rsp_ready_i(rsp_ready&response_allow_i[1:0])'),
      ('.dma_req_valid_i,.dma_req_ready_o,.dma_req_i,','.dma_req_valid_i(dma_req_valid_i&&request_allow_i[2]),.dma_req_ready_o,.dma_req_i,\n    '),
      ('.dma_rsp_valid_o,.dma_rsp_ready_i,.dma_rsp_o,','.dma_rsp_valid_o,.dma_rsp_ready_i(dma_rsp_ready_i&&response_allow_i[2]),.dma_rsp_o,')]
    for before,after in replacements:
        base.need(text.count(before)==1,'adapter reconstruction anchor changed: '+before)
        text=text.replace(before,after,1)
    return text.rstrip()+'\n'

def check_adapter():
    marker='`timescale 1ns/1ps\nmodule cpu06_backlog4_stress_boot_tb;'
    text=BENCH.read_text();base.need(text.count(marker)==1,'missing unique boot test module')
    base.need(text.split(marker)[0].rstrip()+'\n'==adapter_source(),
              'test adapter differs from the exact production wrapper plus symmetric latency gates')

def expected():
    return {f'{stage}/{offered}/{(5 if stage==0 else 7)&~offered}/{winner}/{sharing}':1
      for stage in range(4) for offered in range(1,8) if stage!=0 or offered&2==0
      for winner in range(3) if offered&(1<<winner) for sharing in range(4)}

def parse(text):
    base.need(not re.search(r'%Fatal:|%Error:|UVM_(?:ERROR|FATAL)',text),'boot positive contains simulator failure')
    observed={};events=0;last=0
    pattern=(r'^CPU06_B4_BOOT_CELL stage=(\d+) offered=(\d+) blocked=(\d+) winner=(\d+) sharing=(\d+) '
             r'raw=(\d+) hart0=(\d+) hart1=(\d+) interrupts=1$')
    for match in re.finditer(pattern,text,re.M):
        stage,offered,blocked,winner,sharing,raw,hart0,hart1=map(int,match.groups())
        key=f'{stage}/{offered}/{blocked}/{winner}/{sharing}'
        base.need(key in expected() and key not in observed and raw==(5 if stage==0 else 7),
                  'unexpected/duplicated boot offered/blocked/eligible-grant cell')
        base.need(hart0>=100 and hart1>=100,'vacuous actual-hart boot and sharing program')
        observed[key]=1;events+=hart0+hart1;last=match.end()
    base.need(list(observed)==list(expected()) and len(re.findall(r'^CPU06_B4_BOOT_CELL',text,re.M))==160,
              'incomplete, malformed or reordered real boot product')
    summaries=list(re.finditer(r'^CPU06_B4_BOOT_PASS cells=160 events=(\d+) memory=(\d+) checks=(\d+)$',text,re.M))
    base.need(len(summaries)==1,'missing unique complete boot aggregate')
    total,memory,checks=map(int,summaries[0].groups())
    base.need(total==events and memory>=160*40 and checks>events,
              'boot aggregate disagrees with real-hart retirements or omits pattern memory work')
    base.finish(text,'boot',summaries[0].group(),last)
    return {'boot/'+key:value for key,value in observed.items()}, {'events':events,'memory':memory,'checks':checks,'interrupts':160}

CONTROLS=[('grant','CORRUPT_BOOT_GRANT','CPU06_B4_BOOT_ORACLE CPU06_B4_BOOT_GRANT measured eligible RR winner'),
          ('stage','CORRUPT_BOOT_STAGE','CPU06_B4_BOOT_ORACLE CPU06_B4_BOOT_STAGE observed milestone corruption'),
          ('response','CORRUPT_BOOT_RESPONSE','CPU06_B4_BOOT_ORACLE CPU06_B4_BOOT_STABILITY held actual hart response')]
REACHABILITY={'stages':['secondary-held-reset/primary-M-pattern','both-M-pattern','both-S-pattern','both-S-pattern-after-real-IPI-ack'],
              'raw_offers_by_stage':[5,7,7,7],'sharing':['private-lines','false-shared-words','true-shared-atomic','producer-consumer'],
              'held_client_response_cycles':7,'excluded':'secondary hart cannot request or win while held in reset',
              'adapter':'exact production CPU06 wrapper plus symmetric bounded request/response delivery gates',
              'scope':'all160 actual stage/offered/blocked/eligible-grant/sharing cells; complete programs continue to checked M/S/U/IPI completion'}

def snapshot():
    check_adapter()
    return {**base.source_hashes('stress-boot'),SELF:base.sha(ROOT/SELF),
            'tools/cpu06-backlog4.py':base.sha(ROOT/'tools/cpu06-backlog4.py')}

def run(tool,jobs):
    before=snapshot();binary,built=base.build('stress-boot',tool,jobs)
    metadata={'source_hashes':before,'binary_sha256':built['binary_sha256']};runs=[]
    for name,args,diagnostic in [('positive',[],None),*[(name,['+'+option],diagnostic) for name,option,diagnostic in CONTROLS]]:
        command=[str(binary),*args];log=OUT/('stress-boot-'+name+'.log');code=base.execute(command,log,metadata)
        text=base.body(log.read_text(),command,metadata)
        if diagnostic:base.negative(text,code,diagnostic)
        else:
            base.need(code==0,'boot RTL execution failed: '+text[-3000:]);parse(text)
        runs.append({'name':name,'command':command,'exit_code':code,'log':base.rel(log),
                     'log_sha256':base.sha(log),'expected_fatal':diagnostic})
    base.need(snapshot()==before,'boot source changed during actual executions')
    cells,observations=parse(base.body((OUT/'stress-boot-positive.log').read_text(),runs[0]['command'],metadata))
    report={'schema_version':1,'cpu':6,'status':'pass','source_hashes':before,'build':built,'run_metadata':metadata,
            'runs':runs,'cells':cells,'observations':observations,'defined':160,'unhit':[],
            'reachability':REACHABILITY,'functional_coverage_from_negatives':False}
    base.dump(OUT/'stress-boot-results.json',report);check(report)

def check(report=None):
    if report is None:report=json.loads((OUT/'stress-boot-results.json').read_text())
    base.need(report['schema_version']==1 and report['cpu']==6 and report['status']=='pass' and report['source_hashes']==snapshot(),
              'stale/wrong actual-boot source binding')
    built=report['build'];base.check_build('stress-boot',built);binary=built['directory']+'/sim'
    metadata={'source_hashes':snapshot(),'binary_sha256':built['binary_sha256']}
    base.need(report['run_metadata']==metadata and len(report['runs'])==4,'boot metadata/run inventory changed')
    for item,(name,args,diagnostic) in zip(report['runs'],[('positive',[],None),*[(n,['+'+a],d) for n,a,d in CONTROLS]]):
        command=[binary,*args];path=OUT/('stress-boot-'+name+'.log')
        base.need(item['name']==name and item['command']==command and item['log']==base.rel(path) and
                  item['log_sha256']==base.sha(path) and item['expected_fatal']==diagnostic,'wrong boot command/log/control identity')
        text=base.body(path.read_text(),command,metadata)
        if diagnostic:base.negative(text,item['exit_code'],diagnostic)
        else:
            cells,observations=parse(text)
            base.need(item['exit_code']==0 and report['cells']==cells and report['observations']==observations,
                      'boot report differs from actual observations')
    base.need(report['defined']==160 and report['unhit']==[] and report['reachability']==REACHABILITY and
              report['functional_coverage_from_negatives'] is False,'wrong boot integration product summary')
    print('PASS CPU06 real boot pressure:160 stage/offered/blocked/grant/sharing cells;three exact controls;production adapter bound',flush=True)
    return report

def self_test():
    report=check();count=0
    def reject(operation):
        nonlocal count
        try:operation()
        except (ValueError,KeyError,TypeError):count+=1
        else:raise ValueError('damaged boot integration evidence accepted')
    for field in ['source_hashes','runs','cells','observations','defined','unhit','run_metadata','reachability']:
        damaged=copy.deepcopy(report);damaged[field]=None;reject(lambda d=damaged:check(d))
    run=report['runs'][0];text=base.body((ROOT/run['log']).read_text(),run['command'],report['run_metadata'])
    first=next(line for line in text.splitlines() if line.startswith('CPU06_B4_BOOT_CELL'))
    for damaged in [text.replace(first+'\n','',1),text+first+'\n',text.replace('blocked=4','blocked=0',1),
                    text.replace('winner=0','winner=2',1),text.replace('raw=5','raw=7',1),
                    text.replace('interrupts=1','interrupts=0',1),text+'\n%Error: unrelated\n',
                    re.sub(r'^- [^\n]+: Verilog \$finish\n','',text,flags=re.M)]:
        reject(lambda d=damaged:parse(d))
    for run in report['runs'][1:]:
        text=base.body((ROOT/run['log']).read_text(),run['command'],report['run_metadata'])
        reject(lambda t=text,r=run:base.negative(t.replace(r['expected_fatal'],'WRONG_CHECKER',1),r['exit_code'],r['expected_fatal']))
        reject(lambda t=text,r=run:base.negative(t+'\n%Error: unrelated\n',r['exit_code'],r['expected_fatal']))
    print(f'PASS CPU06 boot integration damaged-evidence controls={count}',flush=True)

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('action',choices=['run','check','self-test'])
    parser.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));parser.add_argument('--jobs',type=int,default=1)
    args=parser.parse_args()
    try:
        if args.action=='run':run(args.verilator,args.jobs)
        elif args.action=='check':check()
        else:self_test()
    except (OSError,ValueError,KeyError,TypeError,subprocess.SubprocessError) as error:raise SystemExit('FAIL CPU06 boot pressure: '+str(error)) from error
