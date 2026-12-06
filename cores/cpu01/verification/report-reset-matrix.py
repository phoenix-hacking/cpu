#!/usr/bin/env python3
"""Extract the executed CPU1 reset matrix from validated canonical UVM logs."""
from __future__ import annotations
import argparse
import hashlib
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / 'tools'))
from evidence import EvidenceError, validate_run  # noqa: E402

PHASES = {
    0: ('fetch_request_held', 0, 0, 0),
    1: ('fetch_response_pending', 1, 0, 0),
    2: ('fetch_response_collision', 1, 1, 0),
    3: ('execute_after_fetch', 0, 0, 0),
    4: ('data_read_request_held', 0, 0, 0),
    5: ('data_write_request_held', 0, 0, 0),
    6: ('data_read_response_pending', 1, 0, 0),
    7: ('data_write_response_pending', 1, 0, 0),
    8: ('data_read_response_collision', 1, 1, 0),
    9: ('data_write_response_collision', 1, 1, 0),
    10: ('successful_retirement', 0, 0, 0),
    11: ('terminal_halted', 0, 0, 0),
    12: ('fetch_request_acceptance_collision', 0, 0, 1),
    13: ('data_read_request_acceptance_collision', 0, 0, 1),
    14: ('data_write_request_acceptance_collision', 0, 0, 1),
    15: ('data_read_completed', 0, 0, 0),
    16: ('data_write_completed', 0, 0, 0),
}


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--close-requirement', action='store_true',
                        help='promote CPU01-V012 only after all current-source cells and GPR epochs validate')
    args = parser.parse_args()
    try:
        expected = {(phase, duration) for phase in PHASES for duration in (1, 4)}
        cells = {f'{PHASES[p][0]}:reset_cycles={d}': 0 for p, d in sorted(expected)}
        source_hashes: dict[str, str] = {}
        runs = []
        for seed in (1, 42):
            log = ROOT / f'build/results/cpu01_reset_test-seed-{seed}.log'
            run = validate_run(log)
            if run['cpu'] != 1 or run['tier'] != 'uvm' or run['result'] != 'pass':
                raise EvidenceError('reset matrix requires positive CPU1 UVM provenance')
            text = log.read_text()
            summary = re.findall(r'^UVM_INFO .*\[CPU01_CHECKED\] completed_cases=(\d+) compared_retirements=(\d+) reset_epochs=(\d+)$', text, re.M)
            if len(summary) != 1 or summary[0][0] != '34' or summary[0][2] != '68':
                raise EvidenceError(f'{log.name}: missing complete 34-program/68-epoch reset campaign')
            observations = re.findall(r'^UVM_INFO .*\[CPU01_RESET_PHASE\] phase=(\d+) duration=(\d+) pending=(\d+) response_collision=(\d+) request_collision=(\d+) armed_retirements=(\d+)$', text, re.M)
            seen = set()
            phase_observations = []
            for values in observations:
                phase, duration, pending, collision, request_collision, armed = map(int, values)
                pair = (phase, duration)
                if pair not in expected or pair in seen:
                    raise EvidenceError(f'{log.name}: unexpected or duplicate reset phase/duration {pair}')
                if (pending, collision, request_collision) != PHASES[phase][1:] or armed < 62:
                    raise EvidenceError(f'{log.name}: phase {phase} has the wrong request/response ownership')
                seen.add(pair)
                cells[f'{PHASES[phase][0]}:reset_cycles={duration}'] += 1
                phase_observations.append({'phase': phase, 'boundary': PHASES[phase][0],
                                           'duration': duration, 'pending_owner': pending,
                                           'response_collision': collision,
                                           'request_collision': request_collision,
                                           'retirements_before_reset': armed})
            if seen != expected:
                raise EvidenceError(f'{log.name}: reset matrix is missing {sorted(expected-seen)}')
            preludes = re.findall(r'^UVM_INFO .*\[CPU01_RESET_PRELUDE\] epoch=(\d+) zero_registers=fffffffe dirty_registers=fffffffe$', text, re.M)
            if sorted(map(int, preludes)) != list(range(1, 69)):
                raise EvidenceError(f'{log.name}: not all 68 epochs checked zero and dirty values of every GPR')
            gprs = re.findall(r'^UVM_INFO .*\[CPU01_RESET_GPRS\] prefix_epochs=(\d+) zero_checks=(\d+) dirty_checks=(\d+)$', text, re.M)
            if gprs != [('68', str(68*31), str(68*31))]:
                raise EvidenceError(f'{log.name}: wrong reset GPR-check totals')
            build = json.loads((ROOT / run['build_manifest']).read_text())
            for name, value in build['inputs']['source_hashes'].items():
                if name in source_hashes and source_hashes[name] != value:
                    raise EvidenceError('reset logs came from inconsistent source snapshots')
                source_hashes[name] = value
            provenance = Path(str(log) + '.run.json')
            runs.append({'log': str(log.relative_to(ROOT)), 'log_sha256': digest(log),
                         'run_provenance': str(provenance.relative_to(ROOT)),
                         'run_provenance_sha256': digest(provenance),
                         'build_fingerprint': run['build_fingerprint'], 'seed': seed,
                         'completed_programs': 34, 'reset_epochs': 68, 'observed_cells': len(seen),
                         'zero_gpr_checks': 68*31, 'dirty_gpr_checks': 68*31,
                         'checked_gpr_mask_each_epoch': 'fffffffe',
                         'phase_observations': phase_observations})
        script = Path(__file__).resolve()
        source_hashes[str(script.relative_to(ROOT))] = digest(script)
        for name in ('cores/cpu01/verification/contract.md', 'cores/cpu01/verification/tests.md'):
            source_hashes[name] = digest(ROOT / name)
        record = {'schema_version': 1, 'cpu': 1, 'status': 'pass',
                  'scope': 'Measured CPU01-V012 phase/duration interaction: 17 legal public-interface reset boundaries by one/four-cycle duration, with zero/dirty GPR prelude checks in all 68 epochs. Full-stage graduation remains separate.',
                  'source_hashes': source_hashes, 'defined': len(cells),
                  'hit': sum(value > 0 for value in cells.values()),
                  'unhit': [name for name, value in cells.items() if value <= 0],
                  'cells': cells, 'runs': runs,
                  'applicability': {
                      'reset_contract': 'Core and endpoint reset together; accepted owners cancel exactly once and a pre-reset response is not permitted after reset release.',
                      'transaction_boundaries': ['request held before acceptance', 'offered acceptance collides with reset', 'accepted owner awaiting response', 'offered response collides with reset', 'response completed'],
                      'transaction_kinds': ['instruction fetch', 'data read', 'data write'],
                      'additional_boundaries': ['successful nonmemory retirement', 'terminal halt'],
                      'controller_phase_mapping': {
                          'FETCH_REQ': [0, 12, 10, 15, 16], 'FETCH_RSP': [1, 2],
                          'EXECUTE': [3], 'DATA_REQ': [4, 5, 13, 14],
                          'DATA_RSP': [6, 7, 8, 9], 'HALTED': [11],
                      },
                      'illegal_combinations': [
                          'An unaccepted request cannot own a response.',
                          'A pending owner with a response not yet offered cannot also have response coincidence.',
                          'A completed response no longer owns an outstanding transaction.',
                          'The one-credit controller cannot accept a second request while awaiting the first response.',
                          'An independently reset core receiving retained fabric traffic is outside the explicitly joint-endpoint reset contract.',
                      ],
                  },
                  'reproduce': 'python3 cores/cpu01/verification/report-reset-matrix.py'}
        for output in (ROOT / 'build/results/cpu01-reset-interactions.json',
                       ROOT / 'cores/cpu01/verification/evidence/reset-matrix.json'):
            output.parent.mkdir(parents=True, exist_ok=True)
            output.write_text(json.dumps(record, indent=2, sort_keys=True) + '\n')
        if args.close_requirement:
            path = ROOT / 'cores/cpu01/verification/requirements.json'
            requirements = json.loads(path.read_text())
            row = next(item for item in requirements['requirements'] if item['id'] == 'CPU01-V012')
            row['evidence'] = [
                {'kind': 'run', 'path': run['run_provenance'], 'result': 'pass',
                 'detail': 'All 34 legal phase/duration observations, 68 independently checked architectural epochs, 2108 zero-GPR checks and 2108 distinct dirty-GPR writes; exact acceptance/response collision flags and pre-reset retirement counts retained in the cell record.'}
                for run in runs
            ] + [
                {'kind': 'coverage', 'path': 'cores/cpu01/verification/evidence/reset-matrix.json',
                 'detail': 'Complete legal controller-phase/ownership/request-response-coincidence/duration matrix for the documented one-credit joint-endpoint reset contract, with explicit illegal combinations and dirty-to-zero GPR observations.'},
                {'kind': 'source', 'path': 'cores/cpu01/verification/contract.md',
                 'detail': 'Both endpoints reset together; old owners are canceled, and a pre-reset response is not permitted after reset release.'},
                {'kind': 'source', 'path': 'cores/cpu01/verification/tests.md',
                 'detail': 'Reviewed mapping of all six controller phases to the 17 legal public-interface reset boundaries and the dependent ownership/collision dimensions.'},
            ]
            row['interaction_evidence'] = [
                {'interaction': interaction, 'required_cells': sorted(cells),
                 'hit_cells': sorted(cells), 'path': 'cores/cpu01/verification/evidence/reset-matrix.json'}
                for interaction in row['required_interactions']
            ]
            row.pop('partial_interaction_evidence', None)
            row['status'] = 'checked'
            row['open'] = []
            path.write_text(json.dumps(requirements, indent=2) + '\n')
        print(f'PASS CPU1 reset interaction: {len(cells)}/{len(cells)} cells, two independent canonical seeds, validated source-bound logs')
        return 0
    except (EvidenceError, OSError, ValueError, KeyError, TypeError, StopIteration) as error:
        print(f'FAIL CPU1 reset interaction: {error}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
