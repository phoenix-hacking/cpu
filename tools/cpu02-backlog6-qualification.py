#!/usr/bin/env python3
"""Bind CPU2's unchanged graduation gates to retained, formal and physical evidence.

run writes evidence and reviewable row proposals. bind is an explicit integration
operation; the physical requirement is never waived by the earlier RTL wrapper.
"""
from __future__ import annotations
import argparse
import copy
import hashlib
import importlib.util
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SELF = Path(__file__).resolve()
BASE = ROOT / 'cores/cpu02/verification/backlog5'
LEDGER = ROOT / 'cores/cpu02/verification/requirements.json'
REPORT = BASE / 'qualification.json'
TARGETS = ['CPU02-G007', 'CPU02-G008']


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, ROOT / path)
    value = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(value)
    return value


legacy = module('cpu2_retained_prerequisites', 'tools/cpu01-04-backlog5.py')
physical = module('cpu2_physical_timing', 'tools/cpu02-backlog6-physical.py')


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def rel(path):
    return str(Path(path).relative_to(ROOT))


def snapshot():
    # Reuse the unmodified prerequisite/formal validators, not their former
    # RTL-only scope statement or ledger binding.
    retained = legacy.snapshot(2)
    timing = physical.check(quiet=True)
    contracts = json.loads((BASE / 'original-contracts.json').read_text())
    if retained['original_contracts'] != contracts:
        raise ValueError('An original CPU2 title or interaction was changed')
    result = copy.deepcopy(retained)
    result['schema_version'] = 2
    result['physical_report'] = rel(physical.REPORT)
    result['physical_report_sha256'] = sha(physical.REPORT)
    result['cells'].update(timing['cells'])
    result['cells'] = dict(sorted(result['cells'].items()))
    result['defined'] = len(result['cells'])
    result['source_hashes'].update({rel(p): sha(p) for p in [
        SELF, physical.SELF, physical.REPORT, BASE / 'original-contracts.json', BASE / 'README.md',
        physical.BASE / 'README.md', physical.BASE / 'NANGATE_LICENSE.txt']})
    result['source_hashes'] = dict(sorted(result['source_hashes'].items()))
    result['scope'] = (
        'Original CPU02-G007 and CPU02-G008 requirements, including the original physical timing clause. '
        'All twelve V scenarios and G001-G006 retain their original source-bound evidence, interaction '
        'maps and reviewed exclusions. Twenty-four actual-source formal proof/cover/mutation/repair '
        'records establish the stated reduced safety and bounded-fairness progress scope. Full production '
        'CPU2 synthesis, legal detailed placement and all-endpoint setup/hold analysis meet a declared '
        '20 ns ideal clock and explicit I/O budgets in Nangate45 typical research technology. Tight-clock '
        'and missing-I/O negatives, wire-RC sensitivity and repaired replay validate that evidence. '
        'The physical report states its single-corner, pre-CTS, estimated-parasitic and reset exclusions; '
        'no fabrication signoff or unrestricted formal ISA/liveness claim is made.')
    return result


def bound_rows(data, record):
    wanted = copy.deepcopy(data)
    keys = sorted(record['cells'])
    for row in wanted['requirements']:
        if row['id'] not in TARGETS:
            continue
        row.update(status='checked', open=[], inapplicability_reason=None,
                   evidence=[
                       dict(kind='coverage', path=rel(REPORT), detail=(
                           'All twelve original V scenarios and G001-G006 prerequisites validate with their '
                           'unchanged source-bound interaction maps and reviewed coverage exclusions. '
                           'The complete original contract also requires the separately identified formal '
                           'and physical evidence below.')),
                       dict(kind='formal', path=rel(BASE / 'formal-results.json'), detail=(
                           'Six actual-source reset-grounded control induction theorems, strict-rank progress '
                           'under explicit four-opportunity endpoint fairness, fourteen reachable covers, '
                           'two production-RTL mutation counterexamples and a repaired conservation proof. '
                           'Formal numerical cutpoints and independently proved lemma dependencies are explicit.')),
                       dict(kind='coverage', path=rel(physical.REPORT), detail=(
                           'Full production CPU2 mapped into licensed Nangate45 typical research cells; '
                           'legal detailed placement, placement-estimated wire RC, declared 20 ns clock '
                           'and I/O delays/loads, complete setup/hold endpoint inventory and characterization '
                           'checks. Tight-clock and missing-I/O negatives, wire-RC sensitivity and repaired '
                           'replay are executed. The 58 constant-zero output exclusions are source-derived; '
                           'pre-CTS, single-corner research timing is distinguished from physical signoff.'))],
                   interaction_evidence=[dict(interaction=t, path=rel(REPORT), required_cells=keys, hit_cells=keys)
                                         for t in row['required_interactions']])
        row.pop('documentary', None)
    return wanted


def check(record=None, allow_open=False, quiet=False):
    value = json.loads(REPORT.read_text()) if record is None else record
    if value != snapshot():
        raise ValueError('Stale or incomplete original CPU2 qualification')
    actual = json.loads(LEDGER.read_text())
    wanted = bound_rows(actual, value)
    if not allow_open and actual != wanted:
        raise ValueError('CPU2 ledger does not bind the full original qualification')
    for row in wanted['requirements']:
        legacy.audit.validate_checked(row, 2)
    if not quiet:
        print('PASS CPU02 original G007/G008 qualification: 18 retained prerequisites, '
              '24 formal records, complete scoped physical timing evidence')
    return value


def run(proposal):
    value = snapshot()
    REPORT.write_text(json.dumps(value, indent=2, sort_keys=True) + '\n')
    data = bound_rows(json.loads(LEDGER.read_text()), value)
    proposal.parent.mkdir(parents=True, exist_ok=True)
    proposal.write_text(json.dumps([r for r in data['requirements'] if r['id'] in TARGETS], indent=2) + '\n')
    check(allow_open=True)
    print('CPU2 row proposals: ' + str(proposal))


def bind():
    value = check(allow_open=True, quiet=True)
    LEDGER.write_text(json.dumps(bound_rows(json.loads(LEDGER.read_text()), value), indent=2) + '\n')
    check()


def self_test():
    value = check(quiet=True)
    variants = []
    for key, content in [('status', 'open'), ('scope', 'RTL-only'), ('physical_report_sha256', 'wrong'),
                         ('cells', {}), ('prerequisites', {}), ('original_contracts', {}),
                         ('source_hashes', {}), ('unhit', ['missing']), ('closure_ids', [])]:
        bad = copy.deepcopy(value); bad[key] = content; variants.append(bad)
    for bad in variants:
        try:
            check(bad, quiet=True)
        except (ValueError, KeyError, TypeError):
            pass
        else:
            raise ValueError('Incomplete original CPU2 qualification was accepted')
    print(f'PASS CPU02 original qualification archive controls={len(variants)}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['run', 'bind', 'check', 'self-test'])
    parser.add_argument('--proposal', type=Path, default=Path('/tmp/cpu02-backlog6-row-proposals.json'))
    parser.add_argument('--allow-open', action='store_true')
    args = parser.parse_args()
    if args.action == 'run':
        run(args.proposal)
    elif args.action == 'bind':
        bind()
    elif args.action == 'check':
        check(allow_open=args.allow_open)
    else:
        self_test()
