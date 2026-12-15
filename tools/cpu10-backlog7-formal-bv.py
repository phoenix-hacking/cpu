#!/usr/bin/env python3
"""Replay CPU10 induction selectors with Bitwuzla on the original Yosys assertion.

The portable checker needs no solver. Preparation and queries require the pinned
smtio and Bitwuzla builds. No solver receives the conclusion as a premise.
"""
import argparse
import gzip
import importlib.util
import io
from pathlib import Path
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from functools import lru_cache

SELF = Path(__file__).resolve()
spec = importlib.util.spec_from_file_location('cpu10_bv_base', SELF.with_name('cpu10-backlog7-formal.py'))
base = importlib.util.module_from_spec(spec)
spec.loader.exec_module(base)
ROOT, OUT = base.ROOT, base.OUT / 'bitvectors'
read, write, sha, digest, rel = base.read, base.write, base.sha, base.digest, base.rel
SOURCE = base.OUT / 'step.smt2.gz'
TARGET = OUT / 'state.smt2.gz'
TOP = 'cpu10_backlog7_properties'
MODEL = '0383436dbd7ae1540d2e40eae67240d2bbfb4147974cc96f7121a6962b298ecc'
STATE = '206d235cff4a4cdc46b13e7ab52e3cd0a9e4ca2ffc59f12ab265c71ee8b9e2bc'
ADAPTER = '3ab59d7fa9808e8f529870868dca27477b5d61f727508c94310e4c19cb59f75e'
SOLVER = 'b50a537c237b31efa728bc8362baa78e31bc3cb90c69e72afdb73b541f5effc7'
SPECS = {s[4]: s for s in base.SPECS if s[2] == 'step'}


def prepare():
    sys.path.insert(0, str(next((base.TOOL / 'lib').glob('python*/site-packages/pyosys/share/python3'))))
    import smtio
    if sha(Path(smtio.__file__)) != ADAPTER:
        raise ValueError('Wrong Yosys unroller')
    base.model_check(read(base.OUT / 'step-model.json'), 'step')
    raw = gzip.decompress(SOURCE.read_bytes())
    if digest(raw) != MODEL:
        raise ValueError('Unexpected source model')
    # smtio offline emission only. Bitwuzla runs both real queries in worker().
    opts = smtio.SmtOpts()
    opts.solver, opts.dummy_file = 'dummy', '/dev/null'
    opts.unroll, opts.logic, opts.debug_file = True, 'QF_BV', io.StringIO()
    emitter = smtio.SmtIo(opts)
    for line in raw.decode().splitlines():
        emitter.write(line)
    emitter.write(f'(declare-fun s () |{TOP}_s|)')
    for name in ('i', 'h', 'u'):
        emitter.write(f'(assert (|{TOP}_{name}| s))')
    for name, width in [('property_select', 6), ('next_checks', 26), ('consequences', 16)]:
        emitter.write(f'(define-fun {name} () (_ BitVec {width}) (|{TOP}_n {name}| s))')
    emitter.write(f'(define-fun objective () Bool (|{TOP}_a| s))')
    stream = opts.debug_file.getvalue().encode()
    if digest(stream) != STATE:
        raise ValueError('One-state expansion changed')
    OUT.mkdir(parents=True, exist_ok=True)
    if TARGET.exists():
        if gzip.decompress(TARGET.read_bytes()) != stream:
            raise ValueError('Archived expansion disagrees with Yosys')
    else:
        base.packed(TARGET, stream)
    print('PASS exact one-state expansion', STATE)


@lru_cache(None)
def state():
    base.model_check(read(base.OUT / 'step-model.json'), 'step')
    stream = gzip.decompress(TARGET.read_bytes())
    if digest(gzip.decompress(SOURCE.read_bytes())) != MODEL or digest(stream) != STATE:
        raise ValueError('Changed source or one-state expansion')
    return stream


def queries(index):
    text = (base.OUT / f'select-{index:02d}.smtc').read_text()
    if index not in SPECS or text != base.selections()[f'select-{index:02d}.smtc']:
        raise ValueError('Changed source selector')
    selector = text.splitlines()[1].removeprefix('assume ').replace('[property_select]', 'property_select')
    premise = state() + f'(assert {selector})\n'.encode()
    return premise, premise + b'(assert (not objective))\n'


def identity(index):
    return {'model': MODEL, 'expansion': STATE, 'smtio': ADAPTER,
            'solver': 'Bitwuzla 0.11.1', 'solver_sha256': SOLVER,
            'source_hashes': base.inputs() | {rel(SELF): sha(SELF), rel(SOURCE): sha(SOURCE),
                                               rel(TARGET): sha(TARGET)},
            'selector': index, 'query_sha256': [digest(q) for q in queries(index)]}


def worker(index):
    import bitwuzla as bv
    if bv.version() != '0.11.1' or sha(Path(bv.__file__)) != SOLVER:
        raise ValueError('Unexpected solver build')
    for q in queries(index):
        # Use fresh instances so the premise and violation are independently solved.
        parser = bv.Parser(bv.TermManager(), bv.Options())
        parser.parse(q.decode(), parse_only=True, parse_file=False)
        print(digest(q), parser.bitwuzla().check_sat(), flush=True)


def command(index):
    return [rel(base.PYTHON), rel(SELF), 'worker', '--select', str(index)]


def validate(row, index):
    name = SPECS[index][0]
    log = OUT / (name + '.log')
    ident = identity(index)
    expected = dict(name=name, kind='bitvector', command=command(index), exit_code=0,
                    input_before=ident, input_after=ident, log_sha256=sha(log))
    if row != expected:
        raise ValueError('Unbound solver invocation or altered model')
    first, second = ident['query_sha256']
    if log.read_text() != f'{first} sat\n{second} unsat\n':
        raise ValueError('Missing satisfiable premise or unproved assertion')
    return row


def check(index):
    return validate(read(OUT / (SPECS[index][0] + '-run.json')), index)


def solve(index):
    name = SPECS[index][0]
    path = OUT / (name + '-run.json')
    if path.exists():
        check(index)
        return
    print('SOLVE', name, flush=True)
    before = identity(index)
    run = subprocess.run(command(index), cwd=ROOT, capture_output=True, timeout=480)
    if run.returncode or run.stderr:
        raise ValueError(str(run.stderr[-1000:]))
    log = OUT / (name + '.log')
    log.write_bytes(run.stdout)
    row = dict(name=name, kind='bitvector', command=command(index), exit_code=run.returncode,
               input_before=before, input_after=identity(index), log_sha256=sha(log))
    write(path, validate(row, index))
    print('PASS', name, flush=True)


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('action', choices=['prepare', 'queries', 'worker', 'check'])
    p.add_argument('--select', type=int, nargs='+', choices=list(SPECS))
    p.add_argument('--jobs', type=int, default=1)
    a = p.parse_args()
    if a.action == 'prepare':
        prepare()
    elif not a.select or len(set(a.select)) != len(a.select):
        p.error('Specify unique source selectors')
    elif a.action == 'worker':
        worker(a.select[0])
    else:
        state()
        with ThreadPoolExecutor(a.jobs) as pool:
            list(pool.map(solve if a.action == 'queries' else check, a.select))
