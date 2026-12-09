#!/usr/bin/env python3
"""Run the finite CPU14 backend/operand/completion/reset completion products."""
import importlib.util
import itertools
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('cpu14_closure_executor', ROOT / 'tools/cpu14-wave3.py')
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)
runner.BUILD = ROOT / 'build/cpu14-backend-reset'
runner.MANIFEST = ROOT / 'cores/cpu14/verification/backend-reset-sources.json'
runner.EVIDENCE = ROOT / 'cores/cpu14/verification/evidence/backend-reset/report.json'
runner.DRIVER = Path(__file__).resolve()
# The Cartesian accepted-event ledgers execute tens of millions of checks.
# Compile hot simulation functions at O1; retain bounded split C++ units and
# single-worker builds. This changes host execution cost, not RTL semantics.
runner.PROFILE = {**runner.PROFILE, 'link': [arg.replace('OPT_FAST=-O0', 'OPT_FAST=-O1')
                  for arg in runner.PROFILE['link']]}
original_observations = runner.observations
original_lint = runner.lint_command

def lint_command(profile, tool):
    return original_lint(profile, tool) + ['-Wno-UNUSEDPARAM']

def domain(tier, run):
    mode = next((int(arg.split('=')[1]) for arg in run.get('arguments', []) if arg.startswith('+MODE=')), 2)
    kind = tier['closure_kind']
    if kind == 'backend':
        rename = {(w, a, s, f) for s in range(4) for w in range(7)
                  for a in range(1 if w < 2 else 4) for f in range(-1, w)}
        return {'rename': (('width','alias','shortage','fault'), rename),
                'schedule': (('set','mask','skew','chain','age'), set(itertools.product(range(5),range(32),range(3),range(2),range(3))))}
    if kind == 'completion':
        return {'completion': (('producers','ports','kill','delay'), set(itertools.product(range(1,256),range(1,3),range(4),range(3))))}
    if kind == 'chain':
        return {'chain': (('length','unit','remote','latency'), set(itertools.product((1,2,6),range(5),range(2 if mode==2 else 1),range(2))))}
    if kind == 'prediction_recovery':
        return {'prediction_recovery': (('recovery','phase'), set(itertools.product(range(3),range(2))))}
    if kind == 'operand':
        remote = range(2 if mode == 2 else 1)
        return {'collector': (('mask','wait','generation','squash','pressure','broadcast'), set(itertools.product(range(1,7),range(3),range(2),range(3),range(2),range(2)))),
                'bank': (('degree','namespace','remote','source','retry'), set(itertools.product(range(4),range(2),remote,range(4),range(3)))),
                'replica': (('bank','namespace','collision','remote'), set(itertools.product(range(tier['parameters']['BANKS']),range(2),range(3),remote)))}
    if kind == 'reset':
        return {'reset': (('mode','policy','target','reset','age'),
                {(mode, policy, target, reset, age) for mode, policy in ((0,0),(1,0),(2,0),(2,1))
                 for target in range(11) if target != 1 or mode == 2 for reset in range(2) for age in range(3)})}
    if kind == 'recycle':
        return {'recycle': (('mode','policy'), {(0,0),(1,0),(2,0),(2,1)})}
    raise runner.Failure('undeclared closure domain')

def observations(text, run, tier):
    result = original_observations(text, run, tier)
    if run.get('fatal_id'):
        return result
    expected = domain(tier, run)
    observed = {kind: set() for kind in expected}
    previous = {kind: 0 for kind in expected}
    for line in text.splitlines():
        if not line.startswith('CPU14_CLOSURE_CELL '):
            continue
        fields = line.split()[1:]
        runner.require(all(token.count('=') == 1 for token in fields), 'malformed closure witness')
        pairs = [token.split('=',1) for token in fields]
        values = dict(pairs)
        kind = values.get('kind')
        runner.require(len(values) == len(pairs) and kind in expected, 'duplicate/unknown witness field or kind')
        keys, cells = expected[kind]
        runner.require(set(values) == {'kind','checks',*keys}, 'wrong closure witness fields')
        cell = tuple(int(values[k]) for k in keys)
        checks = int(values['checks'])
        runner.require(cell in cells and cell not in observed[kind] and checks > previous[kind],
                       'unearned, duplicate or undeclared closure witness')
        previous[kind] = checks
        observed[kind].add(cell)
    runner.require(all(observed[k] == expected[k][1] for k in expected), 'incomplete checked closure product')
    return result

runner.lint_command = lint_command
runner.observations = observations

if __name__ == '__main__':
    try:
        runner.main()
    except (runner.Failure, OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print('FAIL CPU14 backend/reset completion: ' + str(error), flush=True)
        raise SystemExit(1)
