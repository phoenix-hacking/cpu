#!/usr/bin/env python3
"""Bind independent CPU14 finite-search fairness and blocked-store isolation."""
import importlib.util
import itertools
from pathlib import Path
import re
import subprocess
ROOT=Path(__file__).resolve().parent.parent
spec=importlib.util.spec_from_file_location('cpu14_search_executor',ROOT/'tools/cpu14-wave3.py')
runner=importlib.util.module_from_spec(spec);spec.loader.exec_module(runner)
runner.BUILD=ROOT/'build/cpu14-search-isolation'
runner.MANIFEST=ROOT/'cores/cpu14/verification/search-isolation-sources.json'
runner.EVIDENCE=ROOT/'cores/cpu14/verification/evidence/search-isolation/report.json'
runner.DRIVER=Path(__file__).resolve();original_lint=runner.lint_command;original_observations=runner.observations
def lint_command(profile,tool):return original_lint(profile,tool)+['-Wno-UNUSEDPARAM']
def observations(text,run,tier):
    result=original_observations(text,run,tier)
    if run.get('fatal_id'):return result
    expected=set(itertools.product(range(3),(2,8),(2,7)));cells=set();ports=tier['parameters']['SEARCH_PORTS']
    for line in text.splitlines():
        if not line.startswith('CPU14_SEARCH_CELL '):continue
        match=re.fullmatch(r'CPU14_SEARCH_CELL population=(\d+) period=(\d+) hold=(\d+) ports=(\d+) checks=(\d+) max_age=(\d+) accepted=(\d+)',line)
        runner.require(match is not None,'Malformed search fairness witness')
        v=tuple(map(int,match.groups()));cell=v[:3]
        runner.require(cell in expected and cell not in cells and v[3]==ports and v[4]>0 and v[5]<(8+ports-1)//ports,'Invalid search owner fairness bound')
        runner.require(v[6]==(8 if v[0]==0 else 11 if v[0]==1 else 7),'Unexpected physical requests/full-forwarding conservation')
        cells.add(cell)
    runner.require(cells==expected,'Incomplete search retry/generation/store-isolation product')
    return result
runner.lint_command=lint_command;runner.observations=observations
if __name__=='__main__':
    try:runner.main()
    except (runner.Failure,OSError,ValueError,KeyError,subprocess.SubprocessError) as error:
        print('FAIL CPU14 isolated search: '+str(error),flush=True);raise SystemExit(1)
