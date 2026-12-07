#!/usr/bin/env python3
"""Extract measured CPU11 unit submatrices without claiming full stage closure."""
from __future__ import annotations
import hashlib
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / 'tools'))
from evidence import EvidenceError, validate_run  # noqa: E402


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main() -> int:
    try:
        inputs, runs, matrices = {}, [], {}
        descriptions = {
            'width_pairs': ('width_mask', [f'store_bytes={1 << s}:load={load}'
                             for s in range(4) for load in ('LB', 'LH', 'LW', 'LD', 'LBU', 'LHU', 'LWU')]),
            'overlap_classes': ('overlap_mask', ['none', 'partial_requested_bytes', 'all_requested_bytes']),
            'retirement_fault_lane': ('fault_lanes', ['lane=0', 'lane=1']),
            'accepted_prefix': ('prefixes', ['accepted=0', 'accepted=1', 'accepted=2']),
        }
        for tier, marker in [('lsq', 'CPU11_LSQ_PASS'), ('unit', 'CPU11_BACKEND_PASS'), ('cache', 'CPU11_CACHE_PASS')]:
            for seed in (1, 42):
                log = ROOT / f'build/cpu11/results/{tier}-seed-{seed}.log'
                provenance = validate_run(log)
                if (provenance['cpu'], provenance['tier'], provenance['result']) != (11, tier, 'pass'):
                    raise EvidenceError('unit witnesses require positive canonical CPU11 runs')
                matches = re.findall(r'^' + marker + r' (.*)$', log.read_text(), re.M)
                if len(matches) != 1:
                    raise EvidenceError(f'{log.name}: missing unique checked summary')
                metrics = {}
                for item in matches[0].split():
                    field = re.fullmatch(r'([a-z][a-z0-9_]*)=([0-9]+)', item)
                    if field is None or field[1] in metrics:
                        raise EvidenceError(f'{log.name}: malformed or duplicate observation')
                    metrics[field[1]] = int(field[2])
                if metrics.get('seed') != seed:
                    raise EvidenceError(f'{log.name}: wrong seed observation')
                if tier == 'lsq':
                    if metrics.get('widths') != 435 or metrics.get('width_cells') != 28 or metrics.get('overlaps') != 3:
                        raise EvidenceError('LSQ width/offset campaign is incomplete')
                    selected = ('width_pairs', 'overlap_classes')
                elif tier == 'unit':
                    if metrics.get('width') != 2 or metrics.get('priorities') != 3:
                        raise EvidenceError('wrong backend geometry or incomplete priority scenarios')
                    selected = ('retirement_fault_lane', 'accepted_prefix')
                else:
                    selected = ()
                    if any(metrics.get(name, 0) <= 0 for name in ('merge', 'hit_under_miss', 'partial_kill', 'held', 'pressure', 'errors')):
                        raise EvidenceError('cache ownership campaign is vacuous')
                for name in selected:
                    field, labels = descriptions[name]
                    value = metrics.get(field, -1)
                    if value != (1 << len(labels)) - 1:
                        raise EvidenceError(f'{log.name}: missing measured {name} cells')
                    matrix = matrices.setdefault(name, {'field': field, 'cells': {label: 0 for label in labels}})
                    for bit, label in enumerate(labels):
                        matrix['cells'][label] += int(bool(value & (1 << bit)))
                build = json.loads((ROOT / provenance['build_manifest']).read_text())
                for path, value in {**build['inputs']['source_hashes'], **provenance['runner_hashes']}.items():
                    if path in inputs and inputs[path] != value:
                        raise EvidenceError('unit runs use different source snapshots')
                    inputs[path] = value
                sidecar = Path(str(log) + '.run.json')
                runs.append({'tier': tier, 'seed': seed, 'metrics': metrics,
                             'log': str(log.relative_to(ROOT)), 'log_sha256': digest(log),
                             'run_provenance': str(sidecar.relative_to(ROOT)),
                             'run_provenance_sha256': digest(sidecar),
                             'build_fingerprint': provenance['build_fingerprint']})
        script = Path(__file__).resolve()
        inputs[str(script.relative_to(ROOT))] = digest(script)
        inputs['cores/cpu11/verification.md'] = digest(ROOT / 'cores/cpu11/verification.md')
        cells = {f'{name}:{cell}': count for name, matrix in matrices.items() for cell, count in matrix['cells'].items()}
        for matrix in matrices.values():
            matrix.update(defined=len(matrix['cells']), hit=sum(value > 0 for value in matrix['cells'].values()), unhit=[])
        record = {'schema_version': 1, 'cpu': 11, 'status': 'pass', 'source_hashes': inputs,
                  'defined': len(cells), 'hit': len(cells), 'unhit': [], 'cells': cells,
                  'matrices': matrices, 'runs': runs,
                  'count_semantics': 'Each set bit contributes one observed witness per independent seed; counts are not event frequencies.',
                  'scope': 'Measured store-width/load-type product, overlap-class marginal, fault-lane marginal and accepted-prefix marginal. The 435 checked aligned-offset iterations and cache event totals remain aggregate observations; no unseen per-offset or cross-product cell is inferred.',
                  'reproduce': 'python3 cores/cpu11/verification/report-unit-interactions.py'}
        output = ROOT / 'cores/cpu11/verification/evidence/unit-interactions.json'
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(json.dumps(record, indent=2, sort_keys=True) + '\n')
        requirements_path = ROOT / 'cores/cpu11/verification/requirements.json'
        requirements = json.loads(requirements_path.read_text())
        for row in requirements['requirements']:
            names = {'CPU11-V003': ['width_pairs', 'overlap_classes'],
                     'CPU11-V002': ['accepted_prefix'], 'CPU11-V012': ['retirement_fault_lane', 'accepted_prefix']}.get(row['id'])
            if names:
                row['partial_interaction_evidence'] = [{'path': str(output.relative_to(ROOT)), 'matrices': names,
                    'detail': 'Executed bounded products/marginals only; this subset report does not establish the complete original mandatory interaction.'}]
        requirements_path.write_text(json.dumps(requirements, indent=2) + '\n')
        print(f'PASS CPU11 unit witnesses: {len(cells)} measured cells, both seeds, six validated canonical runs; full requirement closure not claimed')
        return 0
    except (EvidenceError, OSError, ValueError, KeyError, TypeError) as error:
        print(f'FAIL CPU11 unit witnesses: {error}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
