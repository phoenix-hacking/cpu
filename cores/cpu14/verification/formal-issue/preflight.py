"""Executed tool and lowering regressions, separate from primary proof credit."""
from __future__ import annotations
import hashlib
import json
from pathlib import Path
import re
import sys
import lowering


def runner():
    # Reuse the live runner instance when invoked as a program or archive import.
    for module in list(sys.modules.values()):
        if getattr(module,'__file__',None)==str(Path(__file__).with_name('run.py')) and hasattr(module,'BUILD'):
            return module
    import run
    return run


def specifications():
    nested='''(set-logic QF_BV)
(declare-fun state () (_ BitVec 64))
(assert (= state (_ bv4294967297 64)))
(assert (not (= ((_ extract 63 0) (concat ((_ extract 63 32) state) ((_ extract 31 0) state))) state)))
(check-sat)
'''
    function='''(set-logic QF_UFBV)
(declare-sort S 0)
(declare-fun q (S) (_ BitVec 32))
(declare-fun s0 () S)
(declare-fun s1 () S)
(define-fun t ((a S) (b S)) Bool (= (q b) (bvurem (bvadd (q a) (_ bv1 32)) (_ bv6 32))))
(assert (= (q s0) (_ bv5 32)))
(assert (t s0 s1))
(assert (not (= (q s1) (_ bv0 32))))
(check-sat)
'''
    allocation='''module preflight(input logic[1:0] tail_d,input logic[15:0] value);
  typedef struct packed {logic valid;logic[15:0] payload;} entry_t;
  localparam int ENTRIES=2;
  entry_t queue_d[ENTRIES],fresh;
  always_comb begin
    fresh.valid=1;fresh.payload=value;
    queue_d[0]='0;queue_d[1]='0;
    for(int formal_slot=0;formal_slot<ENTRIES;formal_slot++)
      if(tail_d==formal_slot)queue_d[formal_slot]=fresh;
    assert(queue_d[0]==(tail_d==0?fresh:17'd0));
    assert(queue_d[1]==(tail_d==1?fresh:17'd0));
  end
endmodule
'''
    repeat='''module preflight(input logic[2:0] retire_number,input logic head);
  logic original,lowered;
  always_comb begin
    original=head;lowered=head;
    // Reference unroll covers every possible 3-bit count, including invalid7.
    for(int i=0;i<7;i++)if(i<retire_number)original=!original;
    for(int formal_retire_step=0;formal_retire_step<2;formal_retire_step++)
      if(formal_retire_step<retire_number)lowered=!lowered;
    assert(retire_number>2||original==lowered);
  end
endmodule
'''
    postfix='''module preflight(input logic[1:0] bank,input logic[7:0] value);
  logic[7:0] reads[4];
  always_comb begin
    for(int i=0;i<4;i++)reads[i]=value;
    reads[bank]=reads[bank]+1;
    for(int i=0;i<4;i++)assert(reads[i]==(i==bank?8'(value+1):value));
  end
endmodule
'''
    counter='''module preflight(input logic clk);
  logic[5:0] cycle=0;
  always_ff @(posedge clk)begin
    if(cycle<63)cycle<=cycle+1;
    assert(CONDITION);
  end
endmodule
'''
    allocation=allocation.replace('for(int formal_slot=0;formal_slot<ENTRIES;formal_slot++)\n      if(tail_d==formal_slot)queue_d[formal_slot]=fresh;', lowering.lower('queue_d[tail_d]=fresh;','cpu14_qualified_backend.sv')[0])
    return [
      {'name':'nested-concat','kind':'smt','source':nested,'mutation':nested.replace('(assert (not (=','(assert (=').replace(' state)))\n(check-sat)',' state))\n(check-sat)')},
      {'name':'state-function','kind':'smt','source':function,'mutation':function.replace('(assert (not (= (q s1) (_ bv0 32))))','(assert (= (q s1) (_ bv0 32)))')},
      {'name':'allocation-static-write','kind':'rtl','source':allocation,'bound':'4','code':0},
      {'name':'bounded-retirement-loop','kind':'rtl','source':repeat,'bound':'4','code':0},
      {'name':'dynamic-postfix-update','kind':'rtl','source':postfix,'bound':'4','code':0},
      {'name':'batched-all-states','kind':'rtl','source':counter.replace('CONDITION','cycle<=31'),'bound':'0:4:32','code':0},
      {'name':'batched-interior-control','kind':'rtl','source':counter.replace('CONDITION','cycle!=17'),'bound':'0:4:32','code':1},
    ]


def commands(spec,out,r):
    if spec['kind']=='smt':
        return {tag:[str(r.ROOT/'.tools/formal/bin/z3'),'-smt2',r.relative(out/(tag+'.smt2'))] for tag in ('positive','control')}
    script=('read_slang --threads 1 --top preflight '+r.relative(out/'source.sv')
       +'; opt -full; memory_map; opt -full; async2sync; dffunmap; opt_clean; write_smt2 -wires '+r.relative(out/'model.smt2'))
    return {'elaborate':[str(r.ROOT/'.tools/formal/bin/yowasp-yosys'),'-Q','-q','-p',script],
      'check':[str(r.ROOT/'.tools/formal/bin/yowasp-yosys-smtbmc'),'-s','z3','--logic','QF_BV','--unroll','--presat','--noprogress','-t',spec['bound'],r.relative(out/'model.smt2')]}


def inspect(row,spec,r):
    out=r.BUILD/'preflight'/spec['name'];expected=commands(spec,out,r)
    if row['name']!=spec['name'] or row['kind']!=spec['kind']:raise ValueError('preflight specification changed')
    artifacts=[]
    if spec['kind']=='smt':
        for tag,source,answer in (('positive',spec['source'],'unsat'),('control',spec['mutation'],'sat')):
            path=out/(tag+'.smt2')
            if path.read_text()!=source:raise ValueError('preflight SMT source changed')
            text=r.check_command(row[tag],expected[tag],0)
            if text.strip()!=answer:raise ValueError('preflight solver result differs')
            artifacts.extend([r.filemeta(path),r.filemeta(out/(tag+'.log'))])
    else:
        path=out/'source.sv'
        if path.read_text()!=spec['source']:raise ValueError('preflight RTL source changed')
        r.check_command(row['elaborate'],expected['elaborate'],0)
        text=r.check_command(row['check'],expected['check'],spec['code'])
        if row['model']!=r.filemeta(out/'model.smt2'):raise ValueError('preflight model differs')
        if spec['code']==0:r.pass_log(text,32 if ':' in spec['bound'] else int(spec['bound']))
        else:
            if text.count('Status: FAILED')!=1 or len(re.findall(r'Assert failed in ',text))!=1 or r.relative(path)+':5.' not in text:
                raise ValueError('preflight interior control failed incorrectly')
            if r.checked_steps(text,'assertions')!=list(range(20)) or r.checked_steps(text,'assumptions')!=list(range(20)):
                raise ValueError('preflight batch interval reporting changed')
        artifacts=[r.filemeta(out/p) for p in ('source.sv','elaborate.log','model.smt2','check.log')]
    if row['artifacts']!=artifacts:raise ValueError('preflight artifact inventory differs')
    return artifacts


def validate(receipt,r=None):
    r=runner() if r is None else r;specs=specifications()
    if receipt['scenario_count']!=7 or receipt['artifact_count']!=28 or len(receipt['scenarios'])!=7:
        raise ValueError('preflight inventory differs')
    artifacts=[]
    for row,spec in zip(receipt['scenarios'],specs):artifacts.extend(inspect(row,spec,r))
    if receipt['artifacts']!=artifacts or len({x['path'] for x in artifacts})!=28:
        raise ValueError('preflight exact member inventory differs')


def execute(tools):
    r=runner();rows=[];artifacts=[]
    for spec in specifications():
        out=r.BUILD/'preflight'/spec['name'];out.mkdir(parents=True,exist_ok=True)
        expected=commands(spec,out,r);row={'name':spec['name'],'kind':spec['kind']}
        if spec['kind']=='smt':
            for tag,source in (('positive',spec['source']),('control',spec['mutation'])):
                (out/(tag+'.smt2')).write_text(source)
                row[tag]=r.run(expected[tag],out/(tag+'.log'),60)
            row['artifacts']=[r.filemeta(out/(tag+suffix)) for tag in ('positive','control') for suffix in ('.smt2','.log')]
        else:
            (out/'source.sv').write_text(spec['source'])
            row['elaborate']=r.run(expected['elaborate'],out/'elaborate.log',120,elaboration=True)
            row['model']=r.filemeta(out/'model.smt2')
            row['check']=r.run(expected['check'],out/'check.log',120,spec['code'])
            row['artifacts']=[r.filemeta(out/p) for p in ('source.sv','elaborate.log','model.smt2','check.log')]
        inspect(row,spec,r);rows.append(row);artifacts.extend(row['artifacts'])
    receipt={'scenario_count':7,'artifact_count':28,'scenarios':rows,'artifacts':artifacts,
             'credit':'tool/source-lowering controls only; no primary formal graduation credit'}
    validate(receipt);r.write(r.BUILD/'preflight.json',receipt)
    return receipt
