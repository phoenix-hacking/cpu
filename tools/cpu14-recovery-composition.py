#!/usr/bin/env python3
"""Bind real same-edge CPU14 instruction-backend and coherent-memory recovery."""
import importlib.util
import itertools
from pathlib import Path
import re
import subprocess
ROOT=Path(__file__).resolve().parent.parent
spec=importlib.util.spec_from_file_location('cpu14_recovery_executor',ROOT/'tools/cpu14-wave3.py')
runner=importlib.util.module_from_spec(spec);spec.loader.exec_module(runner)
runner.BUILD=ROOT/'build/cpu14-recovery-composition'
runner.MANIFEST=ROOT/'cores/cpu14/verification/recovery-composition-sources.json'
runner.EVIDENCE=ROOT/'cores/cpu14/verification/evidence/recovery-composition/report.json'
runner.DRIVER=Path(__file__).resolve();original_observations=runner.observations
def observations(text,run,tier):
    result=original_observations(text,run,tier)
    if run.get('fatal_id'):return result
    expected=set(itertools.product(range(4),(1,2),range(2),range(2),range(2),range(2),range(2)))
    cells=set();edges=[]
    for line in text.splitlines():
      if line.startswith('CPU14_RECOVERY_CELL '):
        match=re.fullmatch(r'CPU14_RECOVERY_CELL profile=(\d+) ports=(\d+) delay=(\d+) branch_older=(\d+) completed=(\d+) pressure=(\d+) probe=(\d+) checks=(\d+)',line)
        runner.require(match is not None,'Malformed recovery interaction witness')
        values=tuple(map(int,match.groups()));cell=values[:7]
        runner.require(cell in expected and cell not in cells and values[7]>0,'Unknown or repeated recovery cell')
        runner.require(len(edges)==len(cells)+1,'Missing exact simultaneous-edge witness')
        edge=edges[-1]
        runner.require(edge[6]==int(not cell[3]) and edge[7]==1 and edge[8]==cell[6],'Edge priority/commit/probe does not match product cell')
        runner.require(edge[5]==(edge[3] if cell[3] else min(edge[1],edge[2])-cell[4]),'Unexpected independently chosen cutoff')
        cells.add(cell)
      elif line.startswith('CPU14_RECOVERY_EDGE '):
        match=re.fullmatch(r'CPU14_RECOVERY_EDGE cycle=(\d+) store=(\d+) return=(\d+) merge=(\d+) branch=(\d+) head=(\d+) cutoff=(\d+) inclusive=(\d+) commit_ready=(\d+) probe=(\d+)',line)
        runner.require(match is not None,'Malformed simultaneous recovery-edge witness')
        v=tuple(map(int,match.groups()));edges.append(v[1:])
        runner.require(v[1]<v[2] and v[1]<v[3] and v[5]<v[1] and v[0]>0,'Invalid dynamic owner age ordering')
    runner.require(cells==expected and len(edges)==len(expected),'Incomplete actual same-cycle composition matrix')
    return result
runner.observations=observations
if __name__=='__main__':
    try:runner.main()
    except (runner.Failure,OSError,ValueError,KeyError,subprocess.SubprocessError) as error:
        print('FAIL CPU14 recovery composition: '+str(error),flush=True);raise SystemExit(1)
