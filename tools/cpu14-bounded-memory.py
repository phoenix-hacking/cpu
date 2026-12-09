#!/usr/bin/env python3
"""Source-bound independent physical memory-port/resource/byte-age qualification."""
import importlib.util
import itertools
from pathlib import Path
import re
import subprocess
ROOT=Path(__file__).resolve().parent.parent
spec=importlib.util.spec_from_file_location('cpu14_bounded_memory_executor',ROOT/'tools/cpu14-wave3.py')
runner=importlib.util.module_from_spec(spec);spec.loader.exec_module(runner)
runner.BUILD=ROOT/'build/cpu14-bounded-memory'
runner.MANIFEST=ROOT/'cores/cpu14/verification/bounded-memory-sources.json'
runner.EVIDENCE=ROOT/'cores/cpu14/verification/evidence/bounded-memory/report.json'
runner.DRIVER=Path(__file__).resolve()
original_lint=runner.lint_command;original_observations=runner.observations
def lint_command(profile,tool):return original_lint(profile,tool)+['-Wno-UNUSEDPARAM']
def observations(text,run,tier):
    result=original_observations(text,run,tier)
    if run.get('fatal_id'):return result
    expected={
      'split':set(itertools.product(range(2),range(2),range(2),range(3),range(7),range(3))),
      'resource':{x for x in itertools.product(range(9),range(2),range(2),range(2)) if x[0]!=5 or x[2]==0},
      'recovery':set(itertools.product(range(2),repeat=3)),
      'reset':set(itertools.product(range(5),range(2),range(2))),
      'protection':set(itertools.product(range(3),range(2),range(2)))}
    observed={key:set() for key in expected}
    patterns={
      'split':r'CPU14_BMEM_SPLIT address_home=(\d+) data_home=(\d+) consumer=(\d+) readiness=(\d+) overlap=(\d+) probe=(\d+)',
      'resource':r'CPU14_BMEM_RESOURCE resource=(\d+) mix=(\d+) page_miss=(\d+) retry=(\d+) search_ports=(\d+) dtlb_ports=(\d+) data_ports=(\d+) checks=(\d+)',
      'recovery':r'CPU14_W3_CELL id=CPU14-V012 group=memory_recovery older_survivor=(\d+) completed_mask=(\d+) probe=(\d+)',
      'reset':r'CPU14_W3_CELL id=CPU14-V014 group=integrated_reset stage=(\d+) write=(\d+) peer=(\d+)',
      'protection':r'CPU14_BMEM_PROTECTION kind=(\d+) warm=(\d+) retry=(\d+) cause=(\d+) checks=(\d+)'}
    prefixes=('CPU14_BMEM_SPLIT ','CPU14_BMEM_RESOURCE ','CPU14_BMEM_PROTECTION ',
              'CPU14_W3_CELL id=CPU14-V012 group=memory_recovery ',
              'CPU14_W3_CELL id=CPU14-V014 group=integrated_reset ')
    for line in text.splitlines():
      if line.startswith(prefixes):runner.require(any(re.fullmatch(pattern,line) for pattern in patterns.values()),'Malformed bounded memory witness')
      for key,pattern in patterns.items():
        match=re.fullmatch(pattern,line)
        if not match:continue
        values=tuple(map(int,match.groups()));cell=values[:4] if key=='resource' else values[:3] if key=='protection' else values
        runner.require(cell in expected[key] and cell not in observed[key],'Unknown/duplicate bounded memory witness')
        if key=='resource':
          runner.require(values[4:7]==tuple(tier['parameters'][p] for p in ('SEARCH_PORTS','DTLB_PORTS','DATA_PORTS')) and values[7]>0,'Wrong physical resource configuration')
        if key=='protection':runner.require(values[3]==(5,7,15)[values[0]] and values[4]>0,'Wrong independently expected permission fault')
        observed[key].add(cell)
    runner.require(observed==expected,'Incomplete actual memory/byte-age/coherence/recovery/reset product')
    return result
runner.lint_command=lint_command;runner.observations=observations
if __name__=='__main__':
    try:runner.main()
    except (runner.Failure,OSError,ValueError,KeyError,subprocess.SubprocessError) as error:
        print('FAIL CPU14 bounded memory: '+str(error),flush=True);raise SystemExit(1)
