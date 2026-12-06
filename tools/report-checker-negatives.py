#!/usr/bin/env python3
"""Record exact, executed checker-negative graduation obligations.

This records observer/checker experiments, never an unexecuted RTL mutant.
Every negative is paired with a passing unmutated run of the same binary.
CPU2 and CPU9 still require specific RTL comparison/priority mutations, and
CPU7 still requires an explicit deliberately wrong predictor experiment.
Those stages intentionally have no complete G003 mapping in this extractor.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re
import sys

from evidence import ROOT, EvidenceError, validate_run


# cell, negative log stem, exact fatal, corresponding unmutated log stem
EXPERIMENTS = {
    1: [
        ('corrupted_load', 'cpu01_mutation_test-seed-1', 'CPU01_DIFF', 'cpu01_smoke_test-seed-1'),
        ('duplicate_retirement', 'cpu01_duplicate_retirement_mutation_test-seed-1',
         'CPU01_DUPLICATE_RETIRE', 'cpu01_smoke_test-seed-1'),
    ],
    3: [
        ('bad_compressed_length', 'cpu03_mutation_test-seed-1', 'CPU03_DIFF', 'cpu03_smoke_test-seed-1'),
        ('stale_refill_installation', 'cpu03_stale_refill_mutation_test-seed-1',
         'CPU03_REFILL_OWNER', 'cpu03_smoke_test-seed-1'),
    ],
    4: [
        ('issued_denied_store', 'cpu04_denied_store_mutation_test-seed-1',
         'CPU04_DENIED_STORE', 'cpu04_pmp_test-seed-1'),
        ('duplicate_mmio_access', 'cpu04_duplicate_mmio_mutation_test-seed-1',
         'CPU04_MMIO_OWNER', 'cpu04_smoke_test-seed-1'),
    ],
    5: [
        ('word_sign_extension', 'cpu05_word_mutation_test-seed-1',
         'CPU05_WORD_EXT', 'cpu05_integer_test-seed-1'),
        ('stale_tlb_permission', 'tlb-permission-mutation', 'CPU05_TLB_PERMISSION', 'arch'),
        ('fp_rounding_bit', 'cpu05_fp_round_mutation_test-seed-1',
         'CPU05_FP_ROUND', 'cpu05_fp_test-seed-1'),
    ],
    6: [
        ('stale_dirty_data', 'cpu06_dirty_data_mutation_test-seed-1',
         'CPU06_DIRTY_VALUE', 'cpu06_coherence_test-seed-1'),
        ('early_ownership_grant', 'cpu06_permission_mutation_test-seed-1',
         'CPU06_PERMISSION', 'cpu06_coherence_test-seed-1'),
        ('duplicate_response', 'cpu06_duplicate_response_mutation_test-seed-1',
         'CPU06_PROTOCOL', 'cpu06_coherence_test-seed-1'),
    ],
    8: [
        ('out_of_order_architectural_write', 'early-write-mutation',
         'CPU08_UNIT_PRECISE_STATE', 'unit-seed-1'),
        ('stale_completion_after_slot_reuse', 'stale-completion-mutation',
         'CPU08_UNIT_ORDERED_VALUE', 'unit-seed-1'),
    ],
    10: [
        ('premature_old_value_reuse', 'lifetime-unit-checker-negative',
         'CPU10_LIFETIME', 'unit-seed-1'),
        ('free_list_snapshot_leak', 'recovery-leak-unit-checker-negative',
         'CPU10_RECOVERY_LEAK', 'unit-seed-1'),
    ],
}


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def relative(path: Path) -> str:
    return path.relative_to(ROOT).as_posix()


def check_negative_log(text: str, cpu: int, fatal: str, uvm: bool) -> None:
    prefix = f'CPU{cpu:02d}'
    if re.search(rf'\[{prefix}_CHECKED\]|\b{prefix}_[A-Z_]*PASS\b|\bPASS {prefix}\b', text):
        raise EvidenceError('negative run also claimed a passing campaign')
    if uvm:
        actual = re.findall(r'^UVM_FATAL[^\n]*?\[([^\]]+)\][^\n]*$', text, re.M)
        if actual != [fatal]:
            raise EvidenceError(f'negative requires exactly one actual UVM fatal at {fatal}')
        if re.findall(r'^UVM_FATAL\s*:\s*(\d+)\s*$', text, re.M) != ['1']:
            raise EvidenceError('negative has an inconsistent UVM fatal summary')
        if re.findall(r'^UVM_ERROR\s*:\s*(\d+)\s*$', text, re.M) != ['0']:
            raise EvidenceError('negative has an inconsistent UVM error summary')
        if re.search(r'^UVM_ERROR[^\n]*\[|%Error:|%Fatal:', text, re.M):
            raise EvidenceError('negative has an additional UVM or simulator failure')
        warnings = re.findall(r'^UVM_WARNING[^\n]*?\[([^\]]+)\]', text, re.M)
        if set(warnings) - {'NO_DPI_USED', 'NO_VISIT_CHECK'}:
            raise EvidenceError('negative has an unreviewed UVM warning')
        if not re.search(r'^-[^\n]*: Verilog \$finish\s*$', text, re.M):
            raise EvidenceError('negative lacks normal UVM fatal-action completion')
    else:
        fatals = re.findall(r'^\[[0-9]+\] %Fatal: ([^\n]+)$', text, re.M)
        errors = re.findall(r'^%Error: ([^\n]+)$', text, re.M)
        if len(fatals) != 1 or not re.search(rf': {re.escape(fatal)}(?: |$)', fatals[0]):
            raise EvidenceError(f'negative requires exactly one standalone fatal at {fatal}')
        location = re.match(r'([^:]+):([0-9]+):', fatals[0])
        if (not location or len(errors) != 1 or
                not errors[0].endswith(f'{location[1]}:{location[2]}: Verilog $stop') or
                'UVM_FATAL' in text):
            raise EvidenceError('negative has an inconsistent or unrelated simulator failure')


def extract(cpu: int) -> dict:
    directory = ROOT / ('build' if cpu == 1 else f'build/cpu{cpu:02d}')
    sources: dict[str, str] = {}
    cells = {}
    rows = []
    for name, negative_name, fatal, positive_name in EXPERIMENTS[cpu]:
        negative_log = directory / f'results/{negative_name}.log'
        positive_log = directory / f'results/{positive_name}.log'
        negative = validate_run(negative_log)
        positive = validate_run(positive_log)
        if (negative['cpu'] != cpu or negative['result'] != 'expected_failure' or
                positive['cpu'] != cpu or positive['result'] != 'pass'):
            raise EvidenceError(f'{name}: wrong CPU or positive/negative run result')
        if negative['build_fingerprint'] != positive['build_fingerprint']:
            raise EvidenceError(f'{name}: positive and negative did not use the same current binary')
        if negative.get('coverage') is not None or negative.get('coverage_sha256') is not None:
            raise EvidenceError(f'{name}: negative run contributes coverage')
        for arg in negative['command']:
            if arg.startswith('+verilator+coverage+file+'):
                coverage = ROOT / arg.removeprefix('+verilator+coverage+file+')
                if coverage.exists():
                    raise EvidenceError(f'{name}: rejected-run coverage file was retained')
        if (directory / f'coverage/{negative_name}.dat').exists():
            raise EvidenceError(f'{name}: rejected-run coverage file was retained')
        check_negative_log(negative_log.read_text(), cpu, fatal, negative['tier'] == 'uvm')
        build = json.loads((ROOT / negative['build_manifest']).read_text())
        for path, value in build['inputs']['source_hashes'].items():
            if path in sources and sources[path] != value:
                raise EvidenceError('negative experiments used inconsistent source snapshots')
            sources[path] = value
        cell = f'{name}:{fatal}'
        cells[cell] = 1
        records = {}
        for kind, log, record in [('negative', negative_log, negative), ('positive', positive_log, positive)]:
            provenance = Path(str(log) + '.run.json')
            records[kind] = {'log': relative(log), 'log_sha256': digest(log),
                             'run_provenance': relative(provenance),
                             'run_provenance_sha256': digest(provenance),
                             'build_fingerprint': record['build_fingerprint'],
                             'result': record['result']}
        rows.append({'experiment': name, 'cell': cell, 'fatal': fatal,
                     'actual_fatal_records': 1, **records})
    script = Path(__file__).resolve()
    plan = ROOT / f'cores/cpu{cpu:02d}/verification.md'
    sources[relative(script)] = digest(script)
    sources[relative(plan)] = digest(plan)
    return {'schema_version': 1, 'cpu': cpu, 'status': 'pass',
            'scope': 'Exact required checker-negative experiments, each paired with a passing unmutated run. No RTL mutation, full scenario-cross, formal or graduation claim.',
            'source_hashes': sources, 'defined': len(cells), 'hit': len(cells),
            'unhit': [], 'cells': cells, 'experiments': rows,
            'reproduce': f'python3 tools/report-checker-negatives.py --cpu {cpu}'}


def record(cpu: int, close: bool) -> None:
    data = extract(cpu)
    destination = ROOT / f'cores/cpu{cpu:02d}/verification/evidence/checker-negatives.json'
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text(json.dumps(data, indent=2, sort_keys=True) + '\n')
    if close:
        path = ROOT / f'cores/cpu{cpu:02d}/verification/requirements.json'
        document = json.loads(path.read_text())
        row = next(item for item in document['requirements'] if item['id'] == f'CPU{cpu:02d}-G003')
        evidence = {}
        for experiment in data['experiments']:
            for kind in ('negative', 'positive'):
                run = experiment[kind]
                evidence[run['run_provenance']] = {
                    'kind': 'run', 'path': run['run_provenance'], 'result': run['result'],
                    'detail': f"{experiment['experiment']}: {'exact ' + experiment['fatal'] + ' rejection' if kind == 'negative' else 'passing unmutated counterpart'}; validated current-source provenance and the same compiled binary.",
                }
        row['evidence'] = [*evidence.values(), {
            'kind': 'coverage', 'path': relative(destination),
            'detail': 'Every named mandatory checker-negative experiment observed exactly one intended fatal, no positive completion and no negative-run coverage; each has a passing unmutated counterpart.',
        }]
        row['interaction_evidence'] = [
            {'interaction': interaction, 'required_cells': sorted(data['cells']),
             'hit_cells': sorted(data['cells']), 'path': relative(destination)}
            for interaction in row['required_interactions']
        ]
        row['status'] = 'checked'
        row['open'] = []
        path.write_text(json.dumps(document, indent=2) + '\n')
    print(f"PASS CPU{cpu:02d} exact checker experiments: {data['hit']}/{data['defined']}; "
          f"G003 {'updated to checked' if close else 'status unchanged'}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cpu', type=int, choices=sorted(EXPERIMENTS), action='append', required=True)
    parser.add_argument('--close-gate', action='store_true', help='close only G003 after every exact experiment validates')
    args = parser.parse_args()
    try:
        for cpu in args.cpu:
            record(cpu, args.close_gate)
        return 0
    except (EvidenceError, OSError, ValueError, KeyError, TypeError, StopIteration) as error:
        print(f'FAIL checker-negative evidence: {error}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
