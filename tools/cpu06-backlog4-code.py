#!/usr/bin/env python3
"""Observe fetched-word, decoded and split-half synchronization on production CPU6."""
from __future__ import annotations
import argparse,copy,importlib.util,itertools,json,re,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('cpu06_b4',ROOT/'tools/cpu06-backlog4.py')
base=importlib.util.module_from_spec(spec);spec.loader.exec_module(base)
OUT=base.OUT;SELF='tools/cpu06-backlog4-code.py'
base.TOPS['code']='cpu06_backlog4_code_tb'

OBSERVER=r'''
  // Observe the implemented frontend representations, not just cache contents.
  logic [1:0] observed_word_valid,observed_spec_valid,observed_prediction;
  logic [1:0] observed_interrupt;
  logic [3:0] observed_engine_state[2];logic [1:0] observed_access_kind[2];
  logic [63:0] observed_pc[2],observed_word_va[2],observed_word_data[2];
  logic [31:0] observed_raw[2],observed_decoded[2];logic [2:0] observed_length[2];
  logic [15:0] observed_second_half[2];
  bit old_word_seen,old_decode_seen,old_first_seen,old_second_seen,remote_word_flush,ipi_word_flush;
  bit [1:0] new_decode_seen;
  bit corrupt_word_flush,corrupt_decode;
  for(genvar h=0;h<2;h++)begin: representation_observer
    assign observed_word_valid[h]=dut.harts[h].cpu.engine.word_valid;
    assign observed_spec_valid[h]=dut.harts[h].cpu.engine.spec_valid;
    assign observed_prediction[h]=dut.harts[h].cpu.engine.pred_inflight;
    assign observed_interrupt[h]=dut.harts[h].cpu.engine.trap_interrupt_q;
    assign observed_engine_state[h]=4'(dut.harts[h].cpu.engine.state);
    assign observed_access_kind[h]=2'(dut.harts[h].cpu.engine.access_kind);
    assign observed_pc[h]=dut.harts[h].cpu.engine.pc;
    assign observed_word_va[h]=dut.harts[h].cpu.engine.word_va;
    assign observed_word_data[h]=dut.harts[h].cpu.engine.word_data;
    assign observed_raw[h]=dut.harts[h].cpu.engine.raw0_q;
    assign observed_decoded[h]=dut.harts[h].cpu.engine.decoded0;
    assign observed_length[h]=dut.harts[h].cpu.engine.len0;
    assign observed_second_half[h]=dut.harts[h].cpu.engine.shifted_word;
  end
  initial begin
    corrupt_word_flush=$test$plusargs("CORRUPT_WORD_FLUSH");
    corrupt_decode=$test$plusargs("CORRUPT_DECODE");
  end
  always @(posedge clk)begin
    bit [1:0] check_flush,check_ipi;
    check_flush=0;check_ipi=0;
    if(!rst_n)begin
      old_word_seen=0;old_decode_seen=0;old_first_seen=0;old_second_seen=0;
      remote_word_flush=0;ipi_word_flush=0;new_decode_seen=0;
    end else begin
      for(int h=0;h<2;h++)begin
        bit [63:0] shifted;bit [31:0] expected,actual;
        require(!observed_spec_valid[h]&&!observed_prediction[h],"CPU06_B4_CODE_NO_PREDICTIVE_STATE");
        if(h==target_hart&&!acknowledged&&observed_word_valid[h]&&
           observed_word_va[h]==((USER_VA+64'(code_offset()))&~64'd7))begin
          shifted=observed_word_data[h]>>(8*(code_offset()%8));
          expected=representation==1?{16'b0,cli(7)}:i_type(7,0,0,10);
          require(shifted[15:0]==expected[15:0],"CPU06_B4_CODE_OLD_WORD_BYTES");
          if(representation==0)require(shifted[31:0]==expected,"CPU06_B4_CODE_OLD_WORD_BYTES");
          old_word_seen=1;
        end
        if(observed_pc[h]==USER_VA+64'(code_offset()))begin
          if(h==target_hart&&!acknowledged&&representation==2&&
             observed_access_kind[h]==1&&observed_engine_state[h]==1)begin
            expected=i_type(7,0,0,10);
            require(observed_raw[h][15:0]==expected[15:0]&&observed_word_valid[h],"CPU06_B4_CODE_FIRST_HALF");
            old_first_seen=1;
          end
          if(h==target_hart&&!acknowledged&&representation==2&&
             observed_access_kind[h]==1&&observed_engine_state[h]==4&&dut.rsp_valid[h]&&dut.rsp_ready[h])begin
            expected=i_type(7,0,0,10);
            require(observed_second_half[h]==expected[31:16],"CPU06_B4_CODE_SECOND_HALF");old_second_seen=1;
          end
          if(observed_engine_state[h]==5)begin
            expected=i_type(acknowledged?9:7,0,0,10);actual=observed_decoded[h];
            if(acknowledged&&corrupt_decode)actual^=32'h200000;
            require(actual==expected,acknowledged?"CPU06_B4_CODE_NEW_DECODE":"CPU06_B4_CODE_OLD_DECODE");
            require(observed_raw[h]==(representation==1?{16'b0,cli(acknowledged?9:7)}:expected)&&
                    observed_length[h]==3'(representation==1?2:4),"CPU06_B4_CODE_RAW_LENGTH");
            require(observed_word_valid[h]==(representation!=2),"CPU06_B4_CODE_SPLIT_WORD_INVALIDATED");
            if(acknowledged)new_decode_seen[h]=1;
            else begin require(h==target_hart,"CPU06_B4_CODE_OLD_DECODE_HART");old_decode_seen=1;end
          end
        end
        if(h==target_hart&&observed_engine_state[h]==7&&observed_decoded[h]==32'h0000100f)begin
          require(observed_word_valid[h],"CPU06_B4_CODE_LIVE_WORD_BEFORE_FENCE");check_flush[h]=1;
        end
        if(h==target_hart&&observed_engine_state[h]==8&&observed_interrupt[h])check_ipi[h]=1;
      end
      #2;
      for(int h=0;h<2;h++)begin
        if(check_flush[h])begin
          bit seen;seen=observed_word_valid[h];if(corrupt_word_flush)seen=1;
          require(!seen&&!observed_spec_valid[h],"CPU06_B4_CODE_WORD_FLUSH");remote_word_flush=1;
        end
        if(check_ipi[h])begin
          require(!observed_word_valid[h]&&!observed_spec_valid[h],"CPU06_B4_CODE_IPI_WORD_FLUSH");ipi_word_flush=1;
        end
      end
    end
  end
'''

def derived_source():
    source=(OUT/'cpu06_backlog4_platform_tb.sv').read_text()
    replacements=[('module cpu06_backlog4_platform_tb;','module cpu06_backlog4_code_tb;'),
                  ('scope_kind<4','scope_kind<1'),('global_kind<3','global_kind<1'),('asid_variant<2','asid_variant<1'),
                  ('CPU06_B4_PLATFORM_','CPU06_B4_CODE_'),('cases_done==432','cases_done==18'),
                  (' events=%0d checks=%0d old=1 new=2 ipi=1",',' events=%0d checks=%0d old=1 new=2 ipi=1 word=1 olddecode=1 newdecode=3 split=%0d fenceclear=1 ipiclear=1",'),
                  ('representation,fence_order,events,checks);','representation,fence_order,events,checks,representation==2);')]
    for before,after in replacements:
        count=4 if before=='CPU06_B4_PLATFORM_' else 1
        base.need(source.count(before)==count,'code observer derivation anchor changed: '+before)
        source=source.replace(before,after,count)
    anchor='    require(!ticket[0].valid&&!ticket[1].valid,"CPU06_B4_DRAINED_RETIREMENT");'
    base.need(source.count(anchor)==1,'code observer completion anchor changed')
    source=source.replace(anchor,anchor+'''
    require(old_word_seen&&old_decode_seen&&new_decode_seen==3&&remote_word_flush&&ipi_word_flush,"CPU06_B4_CODE_COMPLETE_WITNESS");
    require(old_first_seen==(representation==2)&&old_second_seen==(representation==2),"CPU06_B4_CODE_HALF_WITNESS");''')
    return source.replace('\nendmodule\n',OBSERVER+'\nendmodule\n')

def positive(text,seed,delay):
    pattern=(r'^CPU06_B4_CODE_CELL id=(\d+) target=(\d+) scope=0 global=0 asid=0 representation=(\d+) fence_order=(\d+) '
             r'events=(\d+) checks=(\d+) old=1 new=2 ipi=1 word=1 olddecode=1 newdecode=3 split=(\d+) fenceclear=1 ipiclear=1$')
    matches=list(re.finditer(pattern,text,re.M));expected=list(itertools.product(range(2),range(3),range(3)))
    base.need(len(matches)==18 and len(re.findall(r'^CPU06_B4_CODE_CELL',text,re.M))==18,'missing/duplicated code representation cells')
    events=checks=0
    for identity,(match,configuration) in enumerate(zip(matches,expected)):
        values=list(map(int,match.groups()));base.need(values[:4]==[identity,*configuration],'code observation identity changed')
        base.need(values[4]>=250 and values[5]>10000 and values[6]==int(configuration[1]==2),'vacuous code representation witness')
        events+=values[4];checks+=values[5]
    base.finish(text,'code',f'CPU06_B4_CODE_PASS cases=18 events={events} checks={checks} seed={seed} delay={delay}',matches[-1].end())
    return {'cases':18,'events':events,'checks':checks}

NEGATIVES=[('CORRUPT_WORD_FLUSH','CPU06_CORE_CHECK CPU06_B4_CODE_WORD_FLUSH'),
           ('CORRUPT_DECODE','CPU06_CORE_CHECK CPU06_B4_CODE_NEW_DECODE')]

def run(tool,jobs):
    (OUT/'cpu06_backlog4_code_tb.sv').write_text(derived_source())
    binary,built=base.build('code',tool,jobs);runs=[];controls=[]
    metadata={'source_hashes':built['source_hashes'],'binary_sha256':built['binary_sha256']}
    for seed,delay in base.TIMINGS:
        command=[str(binary),f'+SEED={seed}',f'+MAX_DELAY={delay}'];log=OUT/f'code-seed{seed}-delay{delay}.log'
        code=base.execute(command,log,metadata);base.need(code==0,'code observer simulation failed: '+str(log))
        observations=positive(base.body(log.read_text(),command,metadata),seed,delay)
        runs.append({'seed':seed,'delay':delay,'command':command,'metadata':metadata,'exit':code,
                     'log':base.rel(log),'log_sha256':base.sha(log),'observations':observations})
        print(f'PASS CPU06 code representations {seed}/{delay}: 18 real platform programs',flush=True)
    for option,diagnostic in NEGATIVES:
        command=[str(binary),'+SEED=1','+MAX_DELAY=0','+'+option];log=OUT/f'code-negative-{option.lower()}.log'
        code=base.execute(command,log,metadata);base.negative(base.body(log.read_text(),command,metadata),code,diagnostic)
        controls.append({'option':option,'diagnostic':diagnostic,'command':command,'metadata':metadata,'exit':code,
                         'log':base.rel(log),'log_sha256':base.sha(log)})
    report={'cpu':6,'schema_version':1,'status':'pass','build':built,'runs':runs,'controls':controls,
            'runner_sha256':base.sha(ROOT/SELF),'platform_sha256':base.sha(OUT/'cpu06_backlog4_platform_tb.sv')}
    base.dump(OUT/'code-results.json',report);check(report)

def check(report=None):
    if report is None:report=json.loads((OUT/'code-results.json').read_text())
    base.need(report['cpu']==6 and report['schema_version']==1 and report['status']=='pass','wrong code observer identity')
    base.need(report['runner_sha256']==base.sha(ROOT/SELF) and report['platform_sha256']==base.sha(OUT/'cpu06_backlog4_platform_tb.sv'),'stale code observer derivation')
    base.need((OUT/'cpu06_backlog4_code_tb.sv').read_text()==derived_source(),'code observer does not match exact platform adaptation')
    built=report['build'];base.check_build('code',built)
    metadata={'source_hashes':built['source_hashes'],'binary_sha256':built['binary_sha256']}
    base.need([(v['seed'],v['delay']) for v in report['runs']]==base.TIMINGS,'incomplete code observer timing campaign')
    for item in report['runs']:
        path=ROOT/item['log'];command=[built['directory']+'/sim',f"+SEED={item['seed']}",f"+MAX_DELAY={item['delay']}"]
        base.need(item['exit']==0 and item['command']==command and item['metadata']==metadata and base.sha(path)==item['log_sha256'],'wrong code observer execution binding')
        base.need(positive(base.body(path.read_text(),command,metadata),item['seed'],item['delay'])==item['observations'],'invented code observation')
    base.need([(v['option'],v['diagnostic']) for v in report['controls']]==NEGATIVES,'missing code observer negatives')
    for item in report['controls']:
        path=ROOT/item['log'];command=[built['directory']+'/sim','+SEED=1','+MAX_DELAY=0','+'+item['option']]
        base.need(item['command']==command and item['metadata']==metadata and base.sha(path)==item['log_sha256'],'wrong code observer negative binding')
        base.negative(base.body(path.read_text(),command,metadata),item['exit'],item['diagnostic'])
    print('PASS CPU06 V009 representation supplement: 54 programs; old words/decode/split halves; IPI and FENCE.I clears; two exact negatives',flush=True)
    return report

def self_test():
    report=check();count=0
    for field in ['cpu','runs','controls','runner_sha256','platform_sha256']:
        damaged=copy.deepcopy(report);damaged[field]=None
        try:check(damaged)
        except (ValueError,TypeError,KeyError):count+=1
        else:raise ValueError('damaged code report accepted')
    run=report['runs'][0];text=base.body((ROOT/run['log']).read_text(),run['command'],run['metadata'])
    for damaged in [text.replace('word=1','word=0',1),text.replace('fenceclear=1','fenceclear=0',1),
                    text.replace('newdecode=3','newdecode=1',1),text.replace('split=1','split=0',1)]:
        try:positive(damaged,run['seed'],run['delay'])
        except ValueError:count+=1
        else:raise ValueError('missing raw code representation witness accepted')
    print(f'PASS CPU06 code observer damaged-evidence controls={count}',flush=True)

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('action',choices=['run','check','self-test'])
    parser.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));parser.add_argument('--jobs',type=int,default=1)
    args=parser.parse_args()
    try:
        if args.action=='run':run(args.verilator,args.jobs)
        elif args.action=='check':check()
        else:self_test()
    except (OSError,ValueError,KeyError,TypeError) as error:raise SystemExit('FAIL CPU06 code observer: '+str(error)) from error
