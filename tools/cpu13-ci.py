#!/usr/bin/env python3
"""Partition canonical CPU13 execution without dropping or duplicating a run."""
from __future__ import annotations
import argparse
import sys
import cpu13
from cpu13_evidence import EvidenceError

GROUPS = {
    'fast': {'fast', 'inherited'},
    'uvm': {'uvm'},
    'smp': {'smp', 'soc'},
    'frontend': {'frontend', 'unit-small', 'frontend-matrix', 'frontend-reset-matrix',
                 *{f'frontend-owner-l{i}' for i in range(1,9)}},
    'execution': {'cache', 'lsq', 'unit', 'backend-matrix', 'fusion', 'opcache', 'fusion-backend'},
    'predictor': {'wide', 'predictor', 'predictor-matrix', 'service-matrix'},
    'prefetch': {f'ablation-ftq{q}-pf{p}' for q in (2,8) for p in (0,1)},
    'ablation': {'decode-ablation', 'capacity'},
    'context': {'context'},
}


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('group', choices=GROUPS)
    p.add_argument('--jobs', type=int, default=1)
    args = p.parse_args()
    m = cpu13.read_manifest(13)
    assigned = [tier for values in GROUPS.values() for tier in values]
    if len(assigned) != len(set(assigned)) or set(assigned) != set(m['tiers']):
        raise EvidenceError('CI tier partition omits, duplicates or adds a canonical tier')
    chosen = [r['name'] for r in m['runs'] if r['tier'] in GROUPS[args.group]]
    if not chosen:
        raise EvidenceError('empty canonical CI group')
    sys.argv = ['tools/cpu13.py', '--cpu', '13', '--jobs', str(args.jobs), 'regress',
                *[item for name in chosen for item in ('--run', name)]]
    return cpu13.main()


if __name__ == '__main__':
    raise SystemExit(main())
