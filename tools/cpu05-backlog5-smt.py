#!/usr/bin/env python3
"""Emit bit-vector transition systems for the CPU5 source-bound observers."""
import argparse,importlib.util
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];OUT=ROOT/'cores/cpu05/verification/backlog5'
s=importlib.util.spec_from_file_location('source',ROOT/'tools/cpu05-backlog5-formal.py');source=importlib.util.module_from_spec(s);s.loader.exec_module(source)
def generated(target,variant,bit,progress=False):
 text=source.generated(target,variant)
 if target!='pmp':
  mon='''logic formal_reset_seen=0;
  always_ff @(posedge clk_i) begin
    formal_reset_seen<=1;
    if(!formal_reset_seen) assume(!rst_ni);
  end
  always_comb if(formal_reset_seen) assert(proof_targetBIT==0);
'''.replace('proof_targetBIT',"{proof_bad[5],proof_bad[0]}" if progress else f"proof_bad[{source.CONFIG[target]['safe']}]" if bit<0 else f'proof_target{bit}')
 else:mon=f'always_comb assert(proof_bad[0]==0);\n'
 for k in range(0 if progress else source.CONFIG[target]['covers']):mon+=f'always_comb cover('+('formal_reset_seen&&'if target!='pmp'else'')+f'proof_witness[{k}]);\n'
 return text.replace('endmodule',mon+'\nendmodule')
def emit(target,variant,bit,progress=False):
 from pyosys import libyosys as ys
 c=source.CONFIG[target];name=f'{target}-{variant}-'+('progress'if progress else f'property{bit}')
 path=OUT/(name+'.smt.sv');path.write_text(generated(target,variant,bit,progress));smt=OUT/(name+'.smt2')
 inputs=source.inputs(target,variant)[:-1]+[str(path.relative_to(ROOT))]
 blackboxes=['rv64_execute','cpu05_fp_execute','cpu05_pmp','cpu05_csr','cpu05_mmu'] if target=='engine'else[]
 cmd='read_slang -D SYNTHESIS '+''.join('--blackboxed-module '+m+' 'for m in blackboxes)+('-D BOUNDED_FAIRNESS 'if progress else'')+'--top '+c['module']+' '+c['params']+' '+' '.join(inputs)
 print('FORMAL_TOOL '+ys.yosys_maybe_version(),flush=True);print('FRONTEND '+cmd,flush=True)
 design=ys.Design();ys.run_pass(cmd,design);top=design.top_module()
 for w in top.wires_.values():
  if w.port_output:w.port_output=False;w.port_id=0
 top.fixup_ports()
 if blackboxes:
  ys.run_pass('cutpoint -blackbox',design)
  count=sum(str(c.type)=='$anyseq'for m in design.modules_.values()for c in m.cells_.values())
  print('CONSERVATIVE_SYMBOLIC_OUTPUTS '+str(count),flush=True)
  if count<15:raise ValueError('formal helper cutpoints were not preserved as symbolic cells')
 ys.run_pass('prep -top '+c['module']+' -flatten; async2sync; memory_map; opt; dffunmap; opt_clean; write_smt2 -wires '+str(smt.relative_to(ROOT)),design)
 print('SMT_FILE '+str(smt.relative_to(ROOT)),flush=True)
def main():
 p=argparse.ArgumentParser();p.add_argument('--target',choices=source.CONFIG,required=True);p.add_argument('--variant',default='base');p.add_argument('--bit',type=int,default=0);p.add_argument('--progress',action='store_true');a=p.parse_args();emit(a.target,a.variant,a.bit,a.progress)
if __name__=='__main__':main()
