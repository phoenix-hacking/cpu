#!/usr/bin/env python3
"""Read-only observers over actual CPU5 RTL; inductive safety/progress queries."""
from __future__ import annotations
import argparse,hashlib,json,os,re,subprocess,sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];OUT=ROOT/'cores/cpu05/verification/backlog5'
CONFIG={
 'engine':{'module':'cpu05_engine','safe':'3:0','covers':8,'depth':20,'deps':['cpu05_pkg.sv','rv64c_decode.sv','rv64_execute.sv','cpu05_fp_pkg.sv','cpu05_fp_execute.sv','cpu05_pmp.sv','cpu05_csr.sv','cpu05_mmu.sv'],'params':''},
 'pmp':{'module':'cpu05_pmp','safe':'0','covers':4,'depth':1,'deps':['cpu05_pkg.sv'],'params':''},
 'csr':{'module':'cpu05_csr','safe':'3:0','covers':10,'depth':8,'deps':['cpu05_pkg.sv'],'params':''},
 'mmu':{'module':'cpu05_mmu','safe':'4:0','covers':9,'depth':16,'deps':['cpu05_pkg.sv','cpu05_pmp.sv'],'params':''},
 'l2':{'module':'cpu05_l2','safe':'4:0','covers':11,'depth':28,'deps':['cpu05_pkg.sv'],'params':'-G LINES=2'},
}
MUTATIONS={
 ('engine','bad-trap'):("retire0_o.next_pc<=trap_target; retire0_o.trap<=1;","retire0_o.next_pc<=trap_target; retire0_o.trap<=0;"),
 ('l2','bad-sc'):('rsp_q.sc_success<=req_q.kind==MEM_SC&&sc_ok;','rsp_q.sc_success<=req_q.kind==MEM_SC;'),
 ('csr','bad-stack'):('q.mstatus[7]<=q.mstatus[3];','q.mstatus[7]<=1;'),
 ('mmu','bad-epoch'):('if(sfence_i || walk_epoch!=epoch)begin',"if(1'b0)begin"),
 ('pmp','bad-permission'):('(execute_i?cfg_i[entry][2]:(write_i?cfg_i[entry][1]:cfg_i[entry][0]))',"1'b1")}
def generated(target,variant='base'):
 c=CONFIG[target];s=(ROOT/'cores/cpu05/rtl'/f'{c["module"]}.sv').read_text()
 if variant!='base':
  old,new=MUTATIONS[(target,variant)]
  if s.count(old)!=1:raise ValueError('mutation anchor differs: '+variant)
  s=s.replace(old,new)
 if s.count('\n);')!=1 or s.count('endmodule')!=1:raise ValueError('observer insertion differs')
 s=s.replace('\n);',',\n  output logic[31:0] proof_bad,proof_witness,\n  output logic proof_target0,proof_target1,proof_target2,proof_target3,proof_target4,proof_target5\n);')
 return s.replace('endmodule',(OUT/(target+'_observer.sv.inc')).read_text()+'\n'+''.join(f'assign proof_target{k}=proof_bad[{k}];\n' for k in range(6))+'\nendmodule')
def inputs(target,variant):
 return [str((Path('cores/cpu05/rtl')/d))for d in CONFIG[target]['deps']]+[str(Path('cores/cpu05/verification/backlog5')/(target+'-'+variant+'.sv'))]
def worker(target,variant,mode,bit=None,steps=None):
 from pyosys import libyosys as ys
 c=CONFIG[target];print('FORMAL_TOOL '+ys.yosys_maybe_version(),flush=True)
 command='read_slang -D SYNTHESIS '+('-D BOUNDED_FAIRNESS 'if mode=='progress'else'')+'--top '+c['module']+' '+c['params']+' '+' '.join(inputs(target,variant))
 print('FRONTEND '+command,flush=True);design=ys.Design();ys.run_pass(command,design);top=design.top_module()
 for w in top.wires_.values():
  if w.port_output and str(w.name)not in({'\\proof_witness'}if mode=='cover'else {f'\\proof_target{bit}'} if bit is not None else{'\\proof_bad'}):w.port_output=False;w.port_id=0
 top.fixup_ports();ys.run_pass('prep -top '+c['module']+' -flatten; async2sync; dffunmap; memory_map; opt_clean; opt',design)
 if target=='pmp':
  if mode=='cover':query=f'sat -set proof_witness[{bit}] 1 -show proof_witness -set-assumes -timeout 300'
  elif mode=='negative':query='sat -prove proof_bad[0] 0 -falsify -show proof_bad -set-assumes -timeout 300'
  else:query='sat -prove proof_bad[0] 0 -verify -show proof_bad -set-assumes -timeout 300'
 elif mode=='cover':
  n=steps or c['depth'];query=f'sat -seq {n} -set-at 1 rst_ni 0'+''.join(f' -set-at {i} rst_ni 1'for i in range(2,n+1))+f' -set-at {n} proof_witness[{bit}] 1 -show proof_witness -set-assumes -timeout 300'
 elif mode=='negative':query=f"sat -seq {steps or c['depth']} -set-at 1 rst_ni 0 -prove proof_bad[{c['safe']}] 0 -falsify -show proof_bad -set-assumes -timeout 300"
 else:
  field='5'if mode=='progress'else c['safe']; signal=f'proof_target{bit}'if bit is not None else f'proof_bad[{field}]';query=f'sat -seq 2 -tempinduct -maxsteps {steps or 15} -set-at 1 rst_ni 0 -prove {signal} 0 -show proof_bad -set-assumes -verify -timeout 300'
 print('FORMAL_QUERY '+query,flush=True);ys.run_pass(query,design)
def main():
 p=argparse.ArgumentParser();p.add_argument('action',choices=['generate','worker']);p.add_argument('--target',choices=CONFIG,required=True);p.add_argument('--variant',default='base');p.add_argument('--mode',choices=['safety','progress','cover','negative'],default='safety');p.add_argument('--bit',type=int);p.add_argument('--steps',type=int);a=p.parse_args()
 if a.action=='generate':(OUT/(a.target+'-'+a.variant+'.sv')).write_text(generated(a.target,a.variant))
 else:worker(a.target,a.variant,a.mode,a.bit,a.steps)
if __name__=='__main__':main()
