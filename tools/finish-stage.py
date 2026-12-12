#!/usr/bin/env python3
"""Recompute CPU11/12 graduation from executed, current-source evidence.

This is release bookkeeping. All behavioral reference execution, stimulus and
hardware models live in SystemVerilog; this program compares their observations.
It never turns a missing run, unresolved product or absent proof into a pass.
"""
from __future__ import annotations

import argparse
from collections import Counter
import importlib.util
import json
from pathlib import Path
import subprocess
import sys

import advanced
from evidence import ROOT, EvidenceError

THIS = Path(__file__).resolve()


def module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


q = module('stage_qualification', ROOT/'tools/stage-qualification.py')
negative = module('stage_negatives', ROOT/'tools/report-checker-negatives.py')


def require(condition: bool, message: str) -> None:
    if not condition:
        raise EvidenceError(message)


def exact_inventory(observed: list[dict], expected: list[dict]) -> None:
    names = [r['name'] for r in observed]
    require(len(names) == len(set(names)), 'duplicate campaign summary run')
    require(names == [r['name'] for r in expected], 'campaign summary omits, adds or reorders a canonical run')


def exact_bins(observed: dict, expected: dict) -> None:
    require(observed == expected, 'functional summary differs from the raw positive-run databases')
    ordinary, illegal = expected['ordinary'], expected['illegal']
    require(ordinary['defined'] > 0 and ordinary['hit'] == ordinary['defined'] and not ordinary['unhit'],
            'ordinary functional coverage has unobserved bins')
    require(illegal['hit'] == 0, 'positive run observed illegal functional coverage')


def required_coverage_sources(cpu: int, manifest: dict) -> None:
    # These were part of the published starting campaigns. A reduced filter
    # must not turn an unobserved inherited or frontend bin into a closed gate.
    original = {f'cores/cpu{cpu:02d}/verification/uvm/cpu11_uvm_pkg.sv'}
    if cpu == 12:
        original.add('cores/cpu12/verification/uvm/cpu12_uvm_pkg.sv')
    require(original <= set(manifest['coverage_sources']),
            'canonical coverage filter omits an original UVM coverage source')


def campaign(cpu: int) -> dict:
    """Check every original and added run, and recompute positive-only bins."""
    manifest = advanced.read_manifest(cpu)
    q.baseline(cpu, manifest)
    required_coverage_sources(cpu, manifest)
    summary_path = ROOT/f'build/cpu{cpu}/results/summary.json'
    summary = q.load(summary_path)
    require(summary.get('cpu') == cpu and summary.get('status') == 'recorded_passing_campaign',
            'missing current canonical campaign summary')
    exact_inventory(summary['runs'], manifest['runs'])
    require(set(summary['builds']) == set(manifest['tiers']), 'campaign summary omits a compiled tier')
    sources, runs, cells, verified_builds = {}, {}, {}, {}
    tool_versions = set()
    totals = {kind: Counter() for kind in ('ordinary', 'ignore', 'illegal')}
    bin_names = None
    for configured, recorded in zip(manifest['runs'], summary['runs']):
        name = configured['name']
        record, bound_sources, text = q.validate_canonical(cpu, manifest, name)
        if record['tier'] not in verified_builds:
            build = q.load(q.local(record['build_manifest']))
            verified_builds[record['tier']] = {k: v for k, v in build.items() if k != 'inputs'}
            tool_versions.add(build['inputs']['tool']['version'])
        observations = advanced.validate_log(manifest, configured, text)
        require(recorded['tier'] == record['tier'] and recorded['result'] == record['result'] and
                recorded['observations'] == observations and recorded['command'] == record['command'] and
                recorded['log'] == record['log'] and recorded['log_sha256'] == record['log_sha256'] and
                recorded['provenance_sha256'] == record['run_provenance_sha256'] and
                recorded['build_fingerprint'] == record['build_fingerprint'],
                f'{name}: summary differs from its validated execution')
        provenance = q.load(q.local(record['run_provenance']))
        require(recorded['coverage'] == provenance['coverage'] and
                recorded['coverage_sha256'] == provenance['coverage_sha256'],
                f'{name}: summary coverage identity differs')
        for path, checksum in bound_sources.items():
            require(path not in sources or sources[path] == checksum, 'campaign mixes different source snapshots')
            sources[path] = checksum
        runs[name] = dict(record, observations=observations)
        cells[name] = 1
        if provenance['coverage'] is not None:
            require(record['result'] == 'pass' and record['tier'] == 'uvm', 'rejected/non-UVM run contributes functional bins')
            bins = advanced.functional_bins(q.local(provenance['coverage']), set(manifest['coverage_sources']))
            current_names = {kind: set(values) for kind, values in bins.items()}
            require(bin_names is None or current_names == bin_names, 'positive databases disagree on defined bin inventory')
            bin_names = current_names
            for kind in totals:
                totals[kind].update(bins[kind])
    measured = {kind: {'defined': len(values), 'hit': sum(n > 0 for n in values.values()),
                       'unhit': sorted(k for k, n in values.items() if n == 0),
                       'counts': dict(sorted(values.items()))} for kind, values in totals.items()}
    exact_bins(summary['functional_coverage'], measured)
    require(summary['builds'] == verified_builds, 'summary build records differ from validated compiled tiers')
    require(summary['tool_versions'] == sorted(tool_versions), 'summary tool versions differ from validated compiled tiers')
    require(summary['source_hashes'] == sources, 'summary source inventory differs from compiled canonical tiers')
    for path in (THIS, ROOT/'tools/evidence.py', ROOT/'tools/stage-qualification.py',
                 ROOT/f'cores/cpu{cpu}/verification/canonical-baseline.json'):
        sources[q.relative(path)] = q.digest(path)
    return {'schema_version': 1, 'cpu': cpu, 'status': 'pass', 'source_hashes': sources,
            'scope': 'Every preserved original and added canonical command; exact observed outcome; raw positive-only functional bins.',
            'defined': len(cells), 'hit': len(cells), 'unhit': [], 'cells': cells,
            'summary': q.relative(summary_path), 'summary_sha256': q.digest(summary_path),
            'runs': runs, 'functional_coverage': measured,
            'positive_runs': sum(r['result'] == 'pass' for r in runs.values()),
            'checker_negatives': sum(r['result'] == 'expected_failure' for r in runs.values())}


def inherited(record: dict) -> dict:
    require(record['cpu'] == 12, 'inherited gate requires CPU12 as the DUT')
    runs = {name: r for name, r in record['runs'].items() if r['result'] == 'pass'}
    def tiers(*names):
        return [n for n, r in runs.items() if r['tier'] in names]
    def prefixes(*names):
        return [n for n in runs if any(n.startswith(prefix) for prefix in names)]
    groups = {
        'architectural suite': tiers('fast', 'inherited') + prefixes('integer-', 'atomic-', 'compressed-', 'fp-', 'csr-', 'memory-', 'fault-'),
        'memory speculation': tiers('fast', 'lsq', 'cache') + prefixes('independent-', 'violation-', 'byte_forward-', 'split_ready-', 'store_sets-', 'ordering-', 'mshr-', 'memory_recovery-', 'memory_fault-', 'aliases-'),
        'coherence': tiers('smp', 'soc'),
        'translation and precise exceptions': tiers('inherited', 'smp', 'service-matrix') + prefixes('csr-', 'fault-', 'precise-', 'wide_fault-', 'memory_fault-'),
        'interrupts and quiesced reset': tiers('smp') + prefixes('reset-', 'frontend-irq-boundary'),
    }
    required_tiers = {'fast', 'inherited', 'lsq', 'cache', 'smp', 'soc', 'service-matrix'}
    require(required_tiers <= {r['tier'] for r in runs.values()}, 'inherited gate lacks a required CPU12 integration tier')
    require('frontend-irq-boundary' in runs and {'reset-seed-1', 'reset-seed-42'} <= runs.keys(),
            'inherited interrupt/reset controls are missing')
    require(all(groups.values()), 'an inherited obligation has no observed canonical programs')
    selected = sorted(set(n for names in groups.values() for n in names))
    return {'schema_version': 1, 'cpu': 12, 'status': 'pass', 'source_hashes': record['source_hashes'],
            'scope': 'CPU12 full-core architectural, coherent two-hart and service campaigns; finite executable contract, not ISA certification or an OS-boot claim.',
            'defined': len(selected), 'hit': len(selected), 'unhit': [], 'cells': dict.fromkeys(selected, 1),
            'required_interactions': {k: sorted(set(v)) for k, v in groups.items()},
            'runs': {n: runs[n] for n in selected}}


def records(cpu: int) -> tuple[dict[str, dict], dict[str, str]]:
    folder = f'cores/cpu{cpu}/verification'
    all_runs = campaign(cpu)
    output = {f'{folder}/evidence/canonical-campaign.json': all_runs}
    bindings = {}
    for rid, certificate in q.matrices(cpu).items():
        name = f'{folder}/evidence/matrix-{rid.split("-")[1]}.json'
        output[name], bindings[rid] = certificate, name
    checker = f'{folder}/evidence/checker-negatives.json'
    output[checker] = negative.extract(cpu)
    bindings[f'CPU{cpu}-G002'] = checker
    if cpu == 11:
        subprocess.run([sys.executable, str(ROOT/'cores/cpu11/verification/formal/run.py'), '--validate'],
                       cwd=ROOT, check=True, timeout=180)
        name = 'cores/cpu11/verification/formal/evidence.json'
        certificate = q.load(q.local(name))
        require(certificate.get('kind') == 'actual_rtl_bounded_formal' and certificate.get('status') == 'pass' and
                certificate.get('safety_cases') == 8 and certificate.get('reached_covers') == 32,
                'complete actual-RTL safety and cover suite is required')
        output[name], bindings['CPU11-G001'] = certificate, name
    else:
        name = f'{folder}/evidence/inherited.json'
        output[name], bindings['CPU12-G001'] = inherited(all_runs), name
        experiments = module('stage_frontend_experiments', ROOT/f'{folder}/report-frontend-experiments.py')
        name = f'{folder}/evidence/frontend-experiments.json'
        output[name], bindings['CPU12-G003'] = experiments.recompute(), name
    return output, bindings


def interaction_cells(rid: str, interaction: str, certificate: dict) -> list[str]:
    if '-V' in rid:
        require(certificate.get('interaction') == interaction, f'{rid}: original interaction changed')
        selected = sorted(certificate['cells'])
    elif rid == 'CPU11-G001':
        prefix = {'bounded configurations × forwarding priority × violation-before-retire': 'forwarding_and_retirement/',
                  'MSHR consumer/transport ownership × kill/refill/coherence': 'cache_ownership/'}.get(interaction)
        require(prefix is not None, 'unknown original CPU11 formal obligation')
        selected = sorted(k for k in certificate['cells'] if k.startswith(prefix))
    elif rid in ('CPU12-G001', 'CPU12-G003'):
        selected = certificate['required_interactions'].get(interaction, [])
    elif rid == 'CPU12-G002':
        if interaction == 'early FTQ reuse rejection':
            selected = [e['cell'] for e in certificate['experiments'] if e['experiment'] == 'early_ftq_reuse']
        elif interaction == 'obsolete refill rejection':
            selected = [e['cell'] for e in certificate['experiments'] if e['experiment'] == 'obsolete_refill']
        elif interaction == 'positive control':
            selected = sorted(certificate['cells'])
        else:
            raise EvidenceError('unknown original CPU12 checker obligation')
    else:
        selected = sorted(certificate['cells'])
    require(selected and all(certificate['cells'].get(k, 0) > 0 for k in selected), f'{rid}: unobserved interaction')
    return selected


def bind(cpu: int, output: dict[str, dict], bindings: dict[str, str]) -> dict:
    document = q.load(ROOT/f'cores/cpu{cpu}/verification/requirements.json')
    excluded = {r['id'] for r in document['requirements'] if r['status'] == 'not_applicable'}
    require(excluded == ({'CPU11-V013'} if cpu == 11 else set()), 'original applicable requirements cannot be excluded')
    applicable = {r['id'] for r in document['requirements'] if r['status'] != 'not_applicable'}
    require(applicable == set(bindings), 'final qualification must bind every applicable original requirement')
    for row in document['requirements']:
        rid = row['id']
        if rid not in bindings:
            continue
        path = bindings[rid]
        certificate = output[path]
        measured = []
        for interaction in row['required_interactions']:
            cells = interaction_cells(rid, interaction, certificate)
            measured.append({'interaction': interaction, 'path': path, 'required_cells': cells, 'hit_cells': cells})
        row.update(status='checked', open=[], evidence=[{'kind': 'formal' if rid == 'CPU11-G001' else 'coverage',
            'path': path, 'detail': 'Recomputed current-source executed observations; complete finite declared obligations, exact checker controls, and explicit scope limits.'}],
            interaction_evidence=measured)
    return document


def check(cpu: int) -> dict:
    output, bindings = records(cpu)
    for name, record in output.items():
        require(q.load(q.local(name)) == record, f'{name}: stored certificate differs from fresh recomputation')
    document = q.load(ROOT/f'cores/cpu{cpu}/verification/requirements.json')
    require(document == bind(cpu, output, bindings), 'requirements differ from freshly validated complete bindings')
    return output[f'cores/cpu{cpu}/verification/evidence/canonical-campaign.json']


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cpu', required=True, type=int, choices=(11, 12))
    parser.add_argument('--write', action='store_true')
    parser.add_argument('--bind', action='store_true')
    args = parser.parse_args()
    try:
        require(not args.bind or args.write, '--bind requires --write')
        if args.write:
            output, bindings = records(args.cpu)
            document = bind(args.cpu, output, bindings) if args.bind else None
            for name, record in output.items():
                q.write_record(ROOT/name, record)
            if document is not None:
                q.write_record(ROOT/f'cores/cpu{args.cpu}/verification/requirements.json', document)
            record = output[f'cores/cpu{args.cpu}/verification/evidence/canonical-campaign.json']
        else:
            record = check(args.cpu)
        ordinary = record['functional_coverage']['ordinary']
        print(f'PASS CPU{args.cpu} final qualification: {record["positive_runs"]} positives, '
              f'{record["checker_negatives"]} exact negatives, {ordinary["hit"]}/{ordinary["defined"]} ordinary bins; '
              'all applicable finite products and stage gates freshly validated')
        return 0
    except (EvidenceError, OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as exc:
        print(f'FAIL final qualification: {exc}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
