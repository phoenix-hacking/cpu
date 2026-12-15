#!/usr/bin/env python3
"""Validate CPU10's original safety, reachability, mutation and progress archive."""
import argparse
import gzip
import importlib.util
import json
from pathlib import Path
import re
import sys

SELF = Path(__file__).resolve()
ROOT = SELF.parents[1]
sys.path.insert(0, str(SELF.parent))


def load(name):
    spec = importlib.util.spec_from_file_location('cpu10_' + name, SELF.with_name(name + '.py'))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def formal(suffix):
    return load('cpu10-backlog7-formal-' + suffix)


solvers, parts, bv, reach, drain, progress = map(
    formal, ('solvers', 'partitions', 'bv', 'reach', 'drain', 'progress'))
base = solvers.base
OUT, WIT = base.OUT, reach.WIT
read, write, rel, sha = base.read, base.write, base.rel, base.sha
LEDGER = ROOT / 'cores/cpu10/verification/requirements.json'
ORIGINAL = ROOT / 'verification/cpu10-completion/baseline-files/cores/cpu10/verification/requirements.json.gz'
YICES = 'dc09d6e3fac33e32b83afe91db4125f61fbbfb17a59293a4b1161cec94bf3cd8'
BV_SELECTORS = (17, 18, 19, 22, 27, 28, 30, 31)
CROSS_CHECKS = (32, 37)
IDENTITY = 'CPU10-G008'
SCOPE = (
    'Reduced induction on the unchanged CPU10 backend with two ROB slots, 34 physical registers '
    'per namespace, four active architectural names per namespace, six lifetime allocations, '
    'two dispatch and retirement lanes, five issue ports and full-width data and tokens. '
    'Reset, 26 inductive conjuncts, 16 transition consequences, 20 reset covers, three actual '
    'RTL defect witnesses, three corresponding repair obligations and two nonvacuous recovery '
    'implications. Safety permits arbitrary delays. Eventual drain after the last allocation '
    'requires persistent request acceptance, eventual matching retained responses and retirement '
    'service. Excludes unrestricted geometry, token wrap, ISA and physical signoff.')
FAIRNESS = [
    'After the last allocation a continuously offered request eventually handshakes.',
    'Each accepted live request eventually produces its matching result.',
    'A result remains valid and stable until accepted.',
    'A completed live head eventually receives retirement service.',
]


def frozen():
    pins = {
        ORIGINAL: '6df8bdb687ca51e90c49d71c2c4ff6163d4441fe64fa19dfdd89787a1c030cf9',
        OUT / 'prepared.json': 'eee03e861e52cfe6662347e4305790eba3a308beccc8e103cc1839c832e904da',
        WIT / 'prepared.json': '955019a88bdd01809da188b76bcd39e7c50873ec2ee03201176b90b67bb710ea',
        progress.OUT / 'prepared.json': 'ddf6883ba116e5cc40fd46a2bbf371b4d913efc7287138a2978f212d6698243b',
        drain.OUT / 'result.json': 'ae4d7ffebcc2da65f44656ed5dff475bc40e3019f9cf9cc8563684b97af97599',
    }
    if any(sha(p) != h for p, h in pins.items()):
        raise ValueError('Original contract or source preparation changed')
    solvers.prepare_check()
    for row in read(OUT / 'prepared.json')['models']:
        if row != read(OUT / (row['name'] + '-model.json')):
            raise ValueError('Source elaboration receipt differs from preparation')
    for name, text in base.selections().items():
        if (OUT / name).read_text() != text:
            raise ValueError('Changed induction selector')


def yices(row, log, depth):
    if row['solver_sha256'] != YICES or 'Yices 2.6.5' not in row['solver_version']:
        raise ValueError('Solver build changed')
    text = log.read_text()
    for phase in ('assumptions', 'assertions'):
        if re.findall(r'Checking ' + phase + r' in step (\d+)\.\.', text) != list(map(str, range(depth))):
            raise ValueError('Missing satisfiability check or proof step')
    if not text.rstrip().endswith('Status: PASSED') or 'unknown' in text.lower():
        raise ValueError('Inconclusive solver response')


def safety():
    runs = []
    for spec in base.SPECS:
        name, _, _, depth, index = spec
        if index == 10:
            row = parts.check(name, quiet=True)
            if row['leaf_count'] != 192 or len(row['runs']) != 11:
                raise ValueError('Incomplete partition family')
            for sub in row['runs']:
                yices(sub, parts.OUT / (sub['name'] + '.log'), 1)
        elif index in BV_SELECTORS:
            row = bv.check(index)
        else:
            row = solvers.run_check(read(solvers.OUT / (name + '-run.json')), spec)
            yices(row, solvers.OUT / (name + '.log'), depth)
        if row['name'] != name:
            raise ValueError('Mismatched source predicate')
        runs.append(row)
    if len(runs) != 43 or len({r['name'] for r in runs}) != 43:
        raise ValueError('Incomplete safety inventory')
    return runs


def prepare_reach():
    prepared = read(WIT / 'prepared.json')
    if prepared['source_hashes'] != reach.inputs() or [m['name'] for m in prepared['models']] != reach.MODELS:
        raise ValueError('Reachability preparation changed')
    for row, name in zip(prepared['models'], reach.MODELS, strict=True):
        reach.model_check(row, name)
        if row != read(WIT / (name + '-model.json')):
            raise ValueError('Changed reachability compilation receipt')
        if name in reach.MUTATIONS and (WIT / (name + '.sv')).read_text() != reach.mutation(name):
            raise ValueError('Defect is not the exact specified RTL edit')
    original = gzip.decompress((WIT / 'reach.smt2.gz').read_bytes()).decode()
    for spec in reach.SPECS:
        name, model, kind, _, index = spec
        if (WIT / (name + '.smtc')).read_text() != reach.schedule(spec):
            raise ValueError('Changed witness schedule')
        if kind == 'cover':
            raw = gzip.decompress((WIT / (model + '.smt2.gz')).read_bytes())
            if raw.decode() != reach.project_cover(original, index):
                raise ValueError('Cover projection changed source transition')


def observe(path, signal, width, step, mask):
    """Require reset at zero and the named bit at the exact solver-reported step."""
    ids, trace, scopes, tick = {}, {}, [], None
    for line in path.read_text().splitlines():
        words = line.split()
        if not words:
            continue
        if words[0] == '$scope':
            scopes.append(words[2])
        elif words[0] == '$upscope':
            scopes.pop()
        elif words[0] == '$var' and scopes == ['cpu10_backlog7_reach'] and words[4] in ('rst', signal):
            if int(words[2]) != (1 if words[4] == 'rst' else width) or words[4] in ids.values():
                raise ValueError('Ambiguous or changed VCD width')
            ids[words[3]] = words[4]
        elif line.startswith('#'):
            tick = int(line[1:])
        elif len(words) == 2 and words[1] in ids and words[0].startswith('b'):
            trace[tick, ids[words[1]]] = int(words[0][1:], 2)
    if (trace.get((0, 'rst')) != 0 or step <= 0 or trace.get((10 * step, 'rst')) != 1
            or not trace.get((10 * step, signal), 0) & mask):
        raise ValueError('No reset-reachable named event at reported step')


def reachability(safe):
    prepare_reach()
    runs = []
    for spec in reach.SPECS:
        name, model, kind, depth, index = spec
        if name == drain.NAME:
            row = drain.check(quiet=True)
            if row['solver_sha256'] != read(OUT / 'prepared.json')['tool_hashes']['.tools/cpu10-formal/bin/z3']:
                raise ValueError('Wrong drain solver')
            log = drain.OUT / (name + '.log')
        elif name == 'repaired-live-old-values':
            # The original repair is the identical selector-19 induction query.
            # Reuse that accepted proof without counting a second solver run.
            target = bv.SPECS[19]
            if (kind, model, depth, index) != ('repair', 'step', 1, 19) or (
                    WIT / (name + '.smtc')).read_bytes() != (OUT / 'select-19.smtc').read_bytes():
                raise ValueError('The repair no longer matches the proved selector')
            proof = next(r for r in safe if r['name'] == target[0])
            if proof != bv.check(19):
                raise ValueError('Missing source-generation proof')
            row = dict(name=name, kind=kind, model=model, reused=target[0],
                       selector_sha256=sha(WIT / (name + '.smtc')), query_sha256=proof['input_before']['query_sha256'])
        else:
            row = read(WIT / (name + '-run.json'))
            reach.run_check(row, spec)
            log = WIT / (name + '.log')
            if row['solver_sha256'] != YICES:
                raise ValueError('Changed reach solver')
            if kind == 'repair':
                yices(row, log, 1)
        if kind in ('cover', 'negative'):
            text = log.read_text()
            if len(row['witness_hashes']) != 1 or 'unknown' in text.lower():
                raise ValueError('Missing or ambiguous witness')
            path = ROOT / next(iter(row['witness_hashes']))
            if 'Writing trace to VCD file: ' + rel(path) not in text:
                raise ValueError('Wrong raw witness path')
            if kind == 'cover':
                steps = re.findall(r'Reached cover statement in step (\d+) at cpu10_backlog7_reach: '
                                   f'reset_reachable_source_witness_{index} \\(source_witness_{index}\\)', text)
                if len(steps) != 1 or int(steps[0]) >= depth:
                    raise ValueError('Missing original cover')
                observe(path, 'witness', 20, int(steps[0]), 1 << index)
            else:
                steps = re.findall(r'Checking assertions in step (\d+)\.\.', text)
                if not steps or steps != list(map(str, range(len(steps)))) or len(steps) > depth:
                    raise ValueError('Incorrect defect depth')
                if not text.rstrip().endswith('Status: FAILED') or text.count('Assert failed in ') != 1:
                    raise ValueError('Unrelated defect failure')
                observe(path, 'detected', 1, int(steps[-1]), 1)
        runs.append(row)
    if len(runs) != 26 or [r['name'] for r in runs] != [s[0] for s in reach.SPECS]:
        raise ValueError('Incomplete reset or repair inventory')
    return runs


def summary(row):
    return {k: row[k] for k in ('name', 'kind', 'witness_hashes', 'reused', 'query_sha256') if k in row}


def snapshot():
    frozen()
    safe = safety()
    witnesses = reachability(safe)
    fair = progress.check(quiet=True)
    checks = [bv.check(i) for i in CROSS_CHECKS]
    payload = formal('payload')
    ports = payload.check()
    if ports['name'] != bv.SPECS[22][0] or len(ports['runs']) != 6:
        raise ValueError('Incomplete independent port proof')
    cells = {'safety/' + r['name']: 1 for r in safe}
    cells.update({r['kind'] + '/' + r['name']: 1 for r in witnesses})
    cells.update({'progress/' + key: count for key, count in fair['cells'].items()})
    if len(cells) != 73 or set(cells.values()) != {1}:
        raise ValueError('Incomplete CPU10 formal evidence')
    paths = {SELF, ORIGINAL, ROOT / 'tools/cpu09-backlog7-project.py'}
    paths.update(m.SELF for m in (base, solvers, parts, bv, reach, drain, progress, payload))
    paths.update(ROOT / k for k in base.inputs() | reach.inputs())
    paths.update(p for p in OUT.rglob('*') if p.is_file() and '__pycache__' not in p.parts
                 and p not in (OUT / 'results.json', OUT / 'proposed-rows.json'))
    return dict(schema_version=1, cpu=10, status='pass', requirements_closed=[IDENTITY],
                scope=SCOPE, fairness=FAIRNESS, cells=dict(sorted(cells.items())), defined=len(cells), unhit=[],
                runs=list(map(summary, safe + witnesses + fair['runs'])),
                dual_solver_checks=[r['name'] for r in checks],
                port_cross_checks=[r['name'] for r in ports['runs']],
                progress_argument=fair['composition'],
                source_hashes={rel(p): sha(p) for p in sorted(paths)})


def proposal(result):
    rows = json.loads(gzip.decompress(ORIGINAL.read_bytes()))['requirements']
    row = next(r for r in rows if r['id'] == IDENTITY)
    if row['status'] != 'open' or len(row['required_interactions']) != 1:
        raise ValueError('Original G008 changed')
    path, cells = rel(OUT / 'results.json'), sorted(result['cells'])
    row.update(status='checked', open=[], inapplicability_reason=None,
               evidence=[dict(kind='formal', path=path, detail=SCOPE)],
               interaction_evidence=[dict(interaction=row['required_interactions'][0], path=path,
                                          required_cells=cells, hit_cells=cells)])
    return row


def validate(value, expected):
    if value != expected:
        raise ValueError('Formal result differs from original source-bound obligations')


def record():
    result = snapshot()
    write(OUT / 'results.json', result)
    row = proposal(result)
    load('coverage-audit').validate_checked(row, 10)
    write(OUT / 'proposed-rows.json', [row])
    print('PASS CPU10-G008 proposal derived from 73 formal cells. Register separately.')


def check(data=None, quiet=False):
    result = read(OUT / 'results.json') if data is None else data
    validate(result, snapshot())
    row = proposal(result)
    if read(OUT / 'proposed-rows.json') != [row]:
        raise ValueError('Noncanonical formal proposal')
    if [r for r in read(LEDGER)['requirements'] if r['id'] == IDENTITY] != [row]:
        raise ValueError('Canonical G008 proposal is not registered')
    load('coverage-audit').validate_checked(row, 10)
    if not quiet:
        print('PASS CPU10-G008: reset + 26 inductive + 16 consequences, 20 reset witnesses, '
              '3 RTL defects and 3 repairs, 2 nonvacuous progress implications. '
              'Two dual-solver checks and all five port checks agree.')
    return result


def self_test():
    result = check(quiet=True)
    count = 0

    def reject(fn, *args):
        nonlocal count
        try:
            fn(*args)
        except ValueError:
            count += 1
        else:
            raise ValueError('Damaged evidence accepted')

    for field, bad in [('status', 'incomplete'), ('requirements_closed', []), ('source_hashes', {}),
                       ('scope', 'unbounded'), ('fairness', []), ('runs', []), ('port_cross_checks', []),
                       ('dual_solver_checks', []), ('progress_argument', ''), ('unhit', ['missing'])]:
        reject(validate, result | {field: bad}, result)
    for key in result['cells']:
        cells = result['cells'].copy()
        del cells[key]
        reject(validate, result | {'cells': cells}, result)
    for index in BV_SELECTORS + CROSS_CHECKS:
        row = bv.check(index)
        for key, bad in [('exit_code', 1), ('command', []), ('log_sha256', '0' * 64),
                         ('input_before', {}), ('input_after', {})]:
            reject(bv.validate, row | {key: bad}, index)
    for s in reach.SPECS:
        if s[2] == 'negative':
            row = read(WIT / (s[0] + '-run.json'))
            for key, bad in [('exit_code', 0), ('witness_hashes', {}), ('input_before', {})]:
                reject(reach.run_check, row | {key: bad}, s)
    for key in ('command', 'witness_hashes', 'trace'):
        reject(drain.check, read(drain.OUT / 'result.json') | {key: []}, True)
    spec = base.SPECS[1]
    row = read(solvers.OUT / (spec[0] + '-run.json'))
    for key, bad in [('exit_code', 1), ('command', []), ('log_sha256', ''), ('source_hashes', {})]:
        reject(solvers.run_check, row | {key: bad}, spec)
    family = base.SPECS[11][0]
    for sub in (parts.specs(family)[0], parts.specs(family)[-1]):
        row = read(parts.OUT / family / (sub[0] + '-run.json'))
        reject(parts.run_check, row | {'input_before': {}}, family, sub)
    progress.self_test()
    print(f'PASS CPU10 formal damaged-record controls={count} plus supplemental progress controls')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['record', 'check', 'self-test'])
    action = parser.parse_args().action
    {'record': record, 'check': check, 'self-test': self_test}[action]()
