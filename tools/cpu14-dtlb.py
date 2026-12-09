#!/usr/bin/env python3
"""Run and bind real CPU14 exact-access DTLB ownership/port qualification."""
import importlib.util
from pathlib import Path
import re
import subprocess
ROOT=Path(__file__).resolve().parent.parent
spec=importlib.util.spec_from_file_location('cpu14_dtlb_executor',ROOT/'tools/cpu14-wave3.py')
runner=importlib.util.module_from_spec(spec);spec.loader.exec_module(runner)
runner.BUILD=ROOT/'build/cpu14-dtlb'
runner.MANIFEST=ROOT/'cores/cpu14/verification/dtlb-sources.json'
runner.EVIDENCE=ROOT/'cores/cpu14/verification/evidence/dtlb/report.json'
runner.DRIVER=Path(__file__).resolve()
original_lint=runner.lint_command
original_observations=runner.observations
def lint_command(profile,tool):
    return original_lint(profile,tool)+['-Wno-UNUSEDPARAM']
def observations(text,run,tier):
    result=original_observations(text,run,tier)
    if run.get('fatal_id'):return result
    expected={'cold','exact','unrelated-csr','byte-offset','size','direction','fault-first','fault-repeat',
              'context-restored','invalidate-return','parallel-prime','hit-under-walk','lookup-fill','response-retention'}
    expected|={f'context-{i}-{kind}' for i in range(5) for kind in ('prime','miss')}
    cells=set();tokens=set()
    for line in text.splitlines():
        if not line.startswith('CPU14_DTLB_CELL '):continue
        match=re.fullmatch(r'CPU14_DTLB_CELL name=(\S+) entries=(\d+) ports=(\d+) hit=(\d+) token=(\d+)',line)
        runner.require(match is not None,'Malformed exact-access DTLB witness')
        name,entries,ports,hit,token=match.groups()
        runner.require(name in expected and name not in cells and int(entries)==tier['parameters']['ENTRIES']
                       and int(ports)==tier['parameters']['PORTS'] and token not in tokens,'Duplicate/unknown DTLB cell')
        runner.require(int(hit)==int(name in {'exact','unrelated-csr','hit-under-walk','lookup-fill','response-retention'}),'Wrong exact-access hit outcome')
        cells.add(name);tokens.add(token)
    runner.require(cells==expected,'Incomplete exact-access protection/context/port matrix')
    return result
runner.lint_command=lint_command;runner.observations=observations
if __name__=='__main__':
    try:runner.main()
    except (runner.Failure,OSError,ValueError,KeyError,subprocess.SubprocessError) as error:
        print('FAIL CPU14 DTLB: '+str(error),flush=True);raise SystemExit(1)
