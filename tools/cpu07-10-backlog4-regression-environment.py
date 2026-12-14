#!/usr/bin/env python3
"""Set and record the pinned SMT solver for actual native-UVM execution.

This launcher preserves the already archived ordinary regression runner and
records each solver-using command before executing it. It does not adopt any
previous unstamped native run.
"""
from __future__ import annotations
import argparse,hashlib,importlib.util,json,os,subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1];SELF=Path(__file__).resolve();RUNNER=ROOT/'tools/cpu07-10-backlog4-regression.py'
spec=importlib.util.spec_from_file_location('regression',RUNNER);r=importlib.util.module_from_spec(spec);spec.loader.exec_module(r)
def main():
 p=argparse.ArgumentParser();p.add_argument('--cpu',type=int,choices=[8,9,10],required=True);p.add_argument('--jobs',type=int,default=1);p.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'));p.add_argument('--uvm-home',default=str(ROOT/'.tools/uvm'));p.add_argument('--solver',default=str(ROOT/'.tools/python/bin/z3'));a=p.parse_args()
 solver=Path(a.solver).resolve();environment={'VERILATOR_SOLVER':str(solver)+' --in'};os.environ.update(environment)
 identity={'launcher':'tools/'+SELF.name,'launcher_sha256':r.sha(SELF),'runner_sha256':r.sha(RUNNER),'solver':{'path':str(solver),'sha256':r.sha(solver),'version':subprocess.check_output([str(solver),'-version'],text=True).strip()},'environment':environment}
 original=r.execute
 def execute(command,log,timeout=7200):
  native=any(arg.startswith('+UVM_TESTNAME=') for arg in command)
  receipt={**identity,'command':command,'source_hashes':r.snapshot(r.advanced.read_manifest(a.cpu),'uvm')}
  receiptpath=log.with_suffix('.environment.json')
  if native:r.write(receiptpath,receipt)
  code=original(command,log,timeout)
  if native:receipt.update(exit_code=code,raw_log_sha256=r.sha(log));r.write(receiptpath,receipt)
  return code
 r.execute=execute;r.run(a.cpu,a)
if __name__=='__main__':main()
