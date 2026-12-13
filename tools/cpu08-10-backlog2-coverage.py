#!/usr/bin/env python3
"""Bind the frozen CPU8--10 backlog2 matrices to the strict flat-cell audit.

This adapter derives an index; it never compiles or runs a simulator, changes a
canonical report/receipt, or creates new measured cells. The original campaign
validator must accept the complete current source-bound archive before an index
can be written or checked.
"""
from __future__ import annotations

import argparse
import copy
import hashlib
import importlib.util
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
SELF = 'tools/cpu08-10-backlog2-coverage.py'
sys.path.insert(0, str(ROOT / 'tools'))


def load(name: str):
    spec = importlib.util.spec_from_file_location('flat_index_' + name.replace('-', '_'), ROOT / 'tools' / (name + '.py'))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


campaign = load('cpu08-10-backlog2')
audit = load('coverage-audit')


def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def paths(cpu: int) -> tuple[str, str, str]:
    directory = f'cores/cpu{cpu:02}/verification/backlog2'
    return directory + '/results.json', directory + '/coverage.json', directory + '/coverage-bindings.md'


def derive(cpu: int) -> dict:
    report_name, _, note_name = paths(cpu)
    report = json.loads((ROOT / report_name).read_text())
    campaign.validate(cpu, report)
    # The canonical validator has already required every raw cell exactly once,
    # rejected negative-run coverage, and checked the complete raw-artifact set.
    cells = {identity + '/' + cell: count
             for identity in sorted(report['cells'])
             for cell, count in sorted(report['cells'][identity].items())}
    if len(cells) != report['defined'] or any(count != 1 for count in cells.values()):
        raise ValueError('canonical matrix cannot be represented as unique observed flat cells')
    sources = {**report['source_hashes'], **report['artifact_hashes'],
               report_name: sha(ROOT / report_name), SELF: sha(ROOT / SELF),
               note_name: sha(ROOT / note_name)}
    return dict(schema_version=1, cpu=cpu, kind='derived_flat_interaction_index', status='pass',
                canonical_report=report_name, canonical_report_sha256=sha(ROOT / report_name),
                derivation='Exact requirement_id/key projection of the validated canonical cells; no new execution or coverage.',
                requirements=report['requirements'], scope=report['scope'],
                source_hashes=dict(sorted(sources.items())), cells=cells,
                defined=len(cells), hit=len(cells), unhit=[])


def validate_index(cpu: int, record: dict) -> dict:
    expected = derive(cpu)
    if record != expected:
        raise ValueError('derived coverage differs from the exact validated canonical projection or complete hash inventory')
    return expected


def selected_rows(cpu: int, expected: dict) -> tuple[Path, dict, list[dict]]:
    ledger_path = ROOT / f'cores/cpu{cpu:02}/verification/requirements.json'
    ledger = json.loads(ledger_path.read_text())
    selected = [row for row in ledger['requirements'] if row['id'] in expected['requirements']]
    if sorted(row['id'] for row in selected) != expected['requirements']:
        raise ValueError('missing or duplicate eligible requirement row')
    return ledger_path, ledger, selected


def row_keys(expected: dict, identity: str) -> list[str]:
    return sorted(key for key in expected['cells'] if key.startswith(identity + '/'))


def validate_bindings(cpu: int, expected: dict, rows: list[dict] | None = None) -> int:
    _, coverage_name, _ = paths(cpu)
    if rows is None:
        _, _, rows = selected_rows(cpu, expected)
    for row in rows:
        wanted = row_keys(expected, row['id'])
        coverage_paths = [item['path'] for item in row['evidence'] if item['kind'] == 'coverage']
        if row['status'] != 'checked' or row['open'] or coverage_paths != [coverage_name]:
            raise ValueError('eligible requirement is not bound exclusively to its derived coverage index')
        if {item['interaction'] for item in row['interaction_evidence']} != set(row['required_interactions']):
            raise ValueError('required interaction mapping changed')
        for item in row['interaction_evidence']:
            if item['path'] != coverage_name or item['required_cells'] != wanted or item['hit_cells'] != wanted:
                raise ValueError('requirement uses missing, foreign, duplicate or non-namespaced observed cells')
        # This is the release auditor's strict executable-evidence entry point,
        # not the ordinary non-strict metadata/status inventory.
        audit.validate_checked(row, cpu)
    return len(rows)


def write(cpu: int) -> None:
    expected = derive(cpu)
    report_name, coverage_name, _ = paths(cpu)
    ledger_path, ledger, rows = selected_rows(cpu, expected)
    for row in rows:
        wanted = row_keys(expected, row['id'])
        raw = sorted(key.split('/', 1)[1] for key in wanted)
        coverage_items = [item for item in row['evidence'] if item['kind'] == 'coverage']
        if len(coverage_items) != 1 or coverage_items[0]['path'] not in (report_name, coverage_name):
            raise ValueError('refusing to replace unrelated requirement evidence')
        if row['status'] != 'checked' or row['open']:
            raise ValueError('adapter cannot close or weaken a requirement')
        coverage_items[0]['path'] = coverage_name
        for item in row['interaction_evidence']:
            if (item['path'] not in (report_name, coverage_name) or
                    item['required_cells'] not in (raw, wanted) or item['hit_cells'] not in (raw, wanted)):
                raise ValueError('refusing to replace a different or incomplete measured cell set')
            item['path'] = coverage_name
            item['required_cells'] = wanted
            item['hit_cells'] = wanted
    (ROOT / coverage_name).write_text(json.dumps(expected, indent=2, sort_keys=True) + '\n')
    ledger_path.write_text(json.dumps(ledger, indent=2) + '\n')
    count = validate_bindings(cpu, expected)
    print(f'PASS CPU{cpu} wrote exact flat index: {expected["defined"]} cells, {count} strict requirement bindings')


def check(cpu: int) -> tuple[dict, int]:
    _, coverage_name, _ = paths(cpu)
    record = json.loads((ROOT / coverage_name).read_text())
    expected = validate_index(cpu, record)
    count = validate_bindings(cpu, expected)
    print(f'PASS CPU{cpu} flat index: {expected["defined"]} observed cells, {count} strict requirement bindings')
    return expected, count


def negative_tests(cpus: list[int]) -> None:
    controls = 0
    for cpu in cpus:
        expected, _ = check(cpu)
        report_name, _, _ = paths(cpu)
        _, _, rows = selected_rows(cpu, expected)
        first = next(iter(expected['cells']))
        cases = []
        changed = copy.deepcopy(expected)
        del changed['cells'][first]
        cases.append(('missing flat cell', changed))
        changed = copy.deepcopy(expected)
        changed['cells'][first] = 0
        cases.append(('unobserved flat cell', changed))
        changed = copy.deepcopy(expected)
        changed['cells']['CPU99-V999/fabricated=1'] = 1
        changed['defined'] += 1
        changed['hit'] += 1
        cases.append(('fabricated foreign cell', changed))
        changed = copy.deepcopy(expected)
        del changed['source_hashes'][report_name]
        cases.append(('missing canonical report binding', changed))
        changed = copy.deepcopy(expected)
        changed['canonical_report_sha256'] = '0' * 64
        cases.append(('wrong canonical report hash', changed))
        changed = copy.deepcopy(expected)
        del changed['source_hashes'][SELF]
        cases.append(('missing adapter source binding', changed))
        changed = copy.deepcopy(expected)
        artifact = next(name for name in changed['source_hashes'] if name.endswith('/logs/baseline.log'))
        del changed['source_hashes'][artifact]
        cases.append(('missing raw artifact binding', changed))
        for name, changed in cases:
            try:
                validate_index(cpu, changed)
            except ValueError:
                controls += 1
            else:
                raise ValueError(f'negative control accepted {name}')
        # Reproduce the original integration error directly through the shared
        # strict auditor, without changing any real file or audit implementation.
        nested_row = copy.deepcopy(rows[0])
        for item in nested_row['evidence']:
            if item['kind'] == 'coverage':
                item['path'] = report_name
        for item in nested_row['interaction_evidence']:
            item['path'] = report_name
            item['required_cells'] = [key.split('/', 1)[1] for key in item['required_cells']]
            item['hit_cells'] = list(item['required_cells'])
        try:
            audit.validate_checked(nested_row, cpu)
        except audit.EvidenceError as exc:
            if 'mandatory interaction has an unobserved cell' not in str(exc):
                raise ValueError('nested-cell regression failed for an unrelated reason') from exc
            controls += 1
        else:
            raise ValueError('strict auditor accepted the original nested-cell integration error')
        foreign_row = copy.deepcopy(rows[0])
        other_key = next(key for key in expected['cells'] if not key.startswith(foreign_row['id'] + '/'))
        foreign_row['interaction_evidence'][0]['required_cells'][0] = other_key
        foreign_row['interaction_evidence'][0]['hit_cells'][0] = other_key
        try:
            validate_bindings(cpu, expected, [foreign_row])
        except ValueError:
            controls += 1
        else:
            raise ValueError('binding accepted another requirement\'s observed cell')
    print(f'PASS {controls} flat-index rejection controls; all {sum(len(derive(cpu)["requirements"]) for cpu in cpus)} bindings passed strict validate_checked')


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('write', 'check', 'negative-tests'))
    parser.add_argument('--cpu', type=int, choices=(8, 9, 10), action='append')
    args = parser.parse_args()
    cpus = args.cpu or [8, 9, 10]
    try:
        if args.action == 'negative-tests':
            negative_tests(cpus)
        else:
            for cpu in cpus:
                write(cpu) if args.action == 'write' else check(cpu)
    except (OSError, ValueError, KeyError, TypeError, audit.EvidenceError) as exc:
        print('FAIL backlog2 flat index:', exc, file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
