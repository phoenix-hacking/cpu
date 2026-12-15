#!/usr/bin/env python3
"""Split selector 22 by FU request, with a separate solver proof of equivalence."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import importlib.util
from pathlib import Path
import subprocess

SELF = Path(__file__).resolve()
spec = importlib.util.spec_from_file_location('cpu10_payload_bv', SELF.with_name('cpu10-backlog7-formal-bv.py'))
bv = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bv)
OUT, base = bv.OUT / 'payload', bv.base
rel, sha, digest = bv.rel, bv.sha, bv.digest
# Valid bits in the five 812-bit request lanes and their individual payload
# predicates from the pinned expansion. No meaning is assigned by node number
# alone. The equivalence query must prove that these clauses are exhaustive.
PAYLOAD = [41188, 42946, 43015, 43084, 43152]
LABELS = ['equivalence'] + [f'port-{i}' for i in range(5)]


def pair(label):
    prefix = bv.queries(22)[0].decode()
    valid = [f'(= ((_ extract {p} {p}) |UNROLL#27450|) #b1)' for p in range(4059, 0, -812)]
    clauses = [f'(=> {v} (= |UNROLL#{n}| #b1))' for v, n in zip(valid, PAYLOAD, strict=True)]
    if label == 'equivalence':
        goal = '(= objective (and ' + ' '.join(clauses) + '))'
    else:
        i = LABELS.index(label) - 1
        # Prove the payload whenever this port is valid. Require a satisfiable
        # valid-port antecedent before accepting the universal implication.
        prefix += f'(assert {valid[i]})\n'
        goal = f'(= |UNROLL#{PAYLOAD[i]}| #b1)'
    return prefix.encode(), (prefix + f'(assert (not {goal}))\n').encode()


def worker(label):
    import bitwuzla as b
    if b.version() != '0.11.1' or sha(Path(b.__file__)) != bv.SOLVER:
        raise ValueError('Unexpected solver')
    for query in pair(label):
        p = b.Parser(b.TermManager(), b.Options())
        p.parse(query.decode(), parse_only=True, parse_file=False)
        print(digest(query), p.bitwuzla().check_sat(), flush=True)


def command(label):
    return [rel(base.PYTHON), rel(SELF), 'worker', '--label', label]


def inputs(label):
    return dict(parent=bv.identity(22), driver_sha256=sha(SELF),
                queries=[digest(q) for q in pair(label)])


def validate(row, label):
    log = OUT / (label + '.log')
    bound = inputs(label)
    if row != dict(name=label, command=command(label), exit_code=0,
                   input_before=bound, input_after=bound, log_sha256=sha(log)):
        raise ValueError('Changed payload query or solver command')
    a, b = bound['queries']
    if log.read_text() != f'{a} sat\n{b} unsat\n':
        raise ValueError('Vacuous or incomplete port proof')
    return row


def solve(label):
    path = OUT / (label + '-run.json')
    if path.exists():
        return validate(base.read(path), label)
    before = inputs(label)
    print('SOLVE', label, flush=True)
    run = subprocess.run(command(label), cwd=base.ROOT, capture_output=True, timeout=540)
    if run.returncode or run.stderr:
        raise ValueError(str(run.stderr[-1000:]))
    log = OUT / (label + '.log')
    log.write_bytes(run.stdout)
    row = dict(name=label, command=command(label), exit_code=run.returncode,
               input_before=before, input_after=inputs(label), log_sha256=sha(log))
    base.write(path, validate(row, label))
    print('PASS', label, flush=True)


def check():
    rows = [validate(base.read(OUT / (k + '-run.json')), k) for k in LABELS]
    return dict(name=bv.SPECS[22][0], kind='equivalent-port-conjunction', runs=rows)


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('action', choices=['queries', 'worker', 'check'])
    p.add_argument('--jobs', type=int, default=1)
    p.add_argument('--label', choices=LABELS)
    a = p.parse_args()
    if a.action == 'worker':
        worker(a.label)
    elif a.action == 'queries':
        OUT.mkdir(exist_ok=True)
        bv.state()
        with ThreadPoolExecutor(a.jobs) as pool:
            list(pool.map(solve, LABELS))
    else:
        check()
        print('PASS exact payload equivalence and five nonvacuous port implications')
