"""Bounded RTL FIFO proof with arbitrary coincident, missing and independent edges."""
from pathlib import Path
import subprocess
import sys
import tempfile


def solve(filename):
    from pyosys import libyosys as y
    design=y.Design()
    for cmd in [
        f'read_verilog -DSYNTHESIS -formal -sv {filename} verification/formal/fifo.sv',
        'prep -top fifo_check -flatten', 'memory_map', 'async2sync', 'chformal -lower', 'opt_clean',
        'sat -seq 16 -set-at 16 witness 1 -show witness',
        'sat -seq 13 -prove-asserts -verify',
    ]:
        y.run_pass(cmd,design)


def campaign():
    def change(s,old,new):
        if s.count(old)!=1:
            raise ValueError('Unexpected RTL: '+old)
        return s.replace(old,new)
    # Replace only clock events with explicit edge enables. The storage
    # arrays, data path, reset logic and synchronizer stages are unchanged.
    src=Path('rtl/cpu25_async_fifo.sv').read_text().split('`ifndef SYNTHESIS')[0]+'endmodule\n'
    src=change(src,"return (x>>1)^x;","gray=(x>>1)^x;")  # Yosys function-result syntax
    src=change(src,'wclk,wrst_n','clk,we,re,wrst_n')
    src=change(src,'rclk,rrst_n','rrst_n')
    for name,enable in [('wclk','we'),('rclk','re')]:
        src=change(src,f'always_ff @(posedge {name}) begin',f'always_ff @(posedge clk) if({enable}) begin')
    with tempfile.TemporaryDirectory() as tmp:
        path=Path(tmp)/'fifo.sv'
        for bad in (False,True):
            path.write_text(change(src,'~r2[2:1],r2[0]','~r2[2],r2[1:0]') if bad else src)
            proc=subprocess.run([sys.executable,__file__,str(path)],text=True,stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT,timeout=240)
            target='model found: FAIL' if bad else 'no model found: SUCCESS'
            if ('SAT solving finished - model found' not in proc.stdout or
                'SAT proof finished - '+target not in proc.stdout or bool(proc.returncode)!=bad):
                raise ValueError(proc.stdout[-1800:])
            print('FIFO_SAT depth=13 witness_reads=5 mutant=%d result=%s' %
                  (bad,'caught' if bad else 'proved'),flush=True)


if __name__=='__main__':
    if len(sys.argv)>1: solve(sys.argv[1])
    else: campaign()
