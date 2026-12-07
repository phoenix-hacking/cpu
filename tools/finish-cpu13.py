#!/usr/bin/env python3
"""Recompute CPU13 graduation from executed, current-source evidence.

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

import cpu13 as advanced
from cpu13_evidence import ROOT, EvidenceError

THIS = Path(__file__).resolve()


def module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


q = module('stage_qualification', ROOT/'tools/cpu13_qualification.py')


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
    import re
    require(cpu == 13, 'CPU13-only qualification')
    sources = {'cores/cpu13/verification/uvm/cpu13_base_uvm_pkg.sv',
               'cores/cpu13/verification/uvm/cpu13_uvm_pkg.sv'}
    require(sources <= set(manifest['coverage_sources']), 'inherited UVM coverage source removed')
    # Compare actual original covergroup definitions, not merely a bin count.
    for old, new in [('cores/cpu11/verification/uvm/cpu11_uvm_pkg.sv',
                      'cores/cpu13/verification/uvm/cpu13_base_uvm_pkg.sv'),
                     ('cores/cpu12/verification/uvm/cpu12_uvm_pkg.sv',
                      'cores/cpu13/verification/uvm/cpu13_uvm_pkg.sv')]:
        original = re.findall(r'covergroup\s+.*?endgroup', (ROOT/old).read_text(), re.S)
        current = re.findall(r'covergroup\s+.*?endgroup', (ROOT/new).read_text(), re.S)
        require(original and all(group in current for group in original),
                'an inherited covergroup definition was weakened or removed: ' + old)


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
    sources, runs, cells, verified_builds, runner_sources = {}, {}, {}, {}, {}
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
        for path, checksum in provenance.get('runner_hashes', {}).items():
            require(path not in runner_sources or runner_sources[path] == checksum,
                    'campaign mixes different runner snapshots: '+path)
            runner_sources[path] = checksum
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
    # The original summary describes compile inputs. Additional execution
    # supervisors are bound separately after that exact comparison, so their
    # source changes also invalidate a published certificate.
    for path, checksum in runner_sources.items():
        require(path not in sources or sources[path] == checksum,
                'campaign build/runner source collision: '+path)
        sources[path] = checksum
    for path in (THIS, ROOT/'tools/cpu13_evidence.py', ROOT/'tools/cpu13_qualification.py',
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
    """Preserve every CPU12 canonical command and effective acceptance gate."""
    import copy
    original_path = ROOT/'cores/cpu12/verification/sources.json'
    original = q.load(original_path)
    manifest = advanced.read_manifest(13)
    mapping_path = ROOT/'cores/cpu13/verification/inherited-map.json'
    mapping = q.load(mapping_path)
    expected = {r['name']: r for r in original['runs']}
    mapped = {r['baseline']: r for r in mapping['runs']}
    require(len(mapped) == len(mapping['runs']) and set(mapped) == set(expected),
            'inheritance mapping removed, duplicated or added a CPU12 original run')
    current = {r['name']: r for r in manifest['runs']}
    selected = {}
    for name, old in expected.items():
        entries = mapped[name]['runs']
        require(entries and len(entries) == len(set(entries)), 'invalid inherited run mapping')
        changed = old['tier'] not in {'cache','lsq','unit','backend-matrix','wide','predictor','predictor-matrix','service-matrix'}
        require(len(entries) == (4 if changed else 1), 'changed integration/frontend obligations require all four feature modes')
        modes = set()
        for target in entries:
            require(target in current and target in record['runs'], 'inherited execution missing: '+target)
            run = current[target]
            wanted = copy.deepcopy(old)
            wanted['name'] = target
            if 'test' in wanted:
                wanted['test'] = wanted['test'].replace('cpu12_', 'cpu13_')
            if 'fatal_id' in wanted:
                wanted['fatal_id'] = wanted['fatal_id'].replace('CPU12_', 'CPU13_')
            if len(entries) == 4:
                mode = run.get('feature_mode', {})
                pair = (mode.get('fusion'), mode.get('opcache'))
                require(pair in ((0,0),(1,0),(0,1),(1,1)), 'invalid inherited feature mode')
                modes.add(pair)
                wanted['feature_mode'] = mode
                wanted['args'] = wanted.get('args', []) + ([] if pair[0] else ['+FUSION_OFF']) + ([] if pair[1] else ['+OPCACHE_OFF'])
            if wanted.get('exact', {}).get('stage') == 12:
                wanted['exact']['stage'] = 13
            for key, value in wanted.items():
                if key not in ('minimum', 'exact'):
                    require(run.get(key) == value, f'inherited command changed: {name}/{key}')
            for kind in ('minimum', 'exact'):
                before = {**original['tiers'][old['tier']].get(kind, {}), **old.get(kind, {})}
                after = {**manifest['tiers'][run['tier']].get(kind, {}), **run.get(kind, {})}
                if before.get('stage') == 12:
                    before['stage'] = 13
                if old['tier'] == 'backend-matrix' and before.get('cpu') == 12:
                    before['cpu'] = 13
                require(all(after.get(k, -1) >= v if kind == 'minimum' else after.get(k) == v
                            for k, v in before.items()), 'inherited acceptance gate weakened: '+name)
            selected[target] = record['runs'][target]
        if len(entries) == 4:
            require(modes == {(0,0),(1,0),(0,1),(1,1)}, 'inherited four-mode product incomplete')
    # Full-core and all changed frontend obligations must use actual CPU13 RTL.
    for tier in ('fast', 'inherited', 'uvm', 'smp', 'soc'):
        require('cores/cpu13/rtl/cpu13_core.sv' in manifest['tiers'][tier]['sources'],
                'inherited integration fixture does not compile the actual CPU13 core')
    sources = dict(record['source_hashes'])
    for path in (mapping_path, original_path, THIS):
        sources[q.relative(path)] = q.digest(path)
    return {'schema_version': 1, 'cpu': 13, 'status': 'pass', 'source_hashes': sources,
            'scope': 'Every CPU12 canonical command retained, with actual changed CPU13 integration paths in all four feature configurations.',
            'original_runs': len(expected), 'defined': len(selected), 'hit': len(selected), 'unhit': [],
            'cells': dict.fromkeys(sorted(selected), 1), 'runs': selected}


def negatives(record: dict) -> dict:
    selected = {n: r for n, r in record['runs'].items() if r['result'] == 'expected_failure'}
    mandatory = {'stale-decoded-code-negative', 'collapsed-retirement-negative', 'translated-stale-code-negative'}
    require(mandatory <= set(selected), 'CPU13 stale-code/original-retirement controls are absent')
    # campaign() already requires the exact exit classification, signature,
    # command, source-bound binary and absence of a positive marker for each.
    return {'schema_version': 1, 'cpu': 13, 'status': 'pass', 'source_hashes': record['source_hashes'],
            'scope': 'Every inherited and CPU13 checker negative must fail only at its declared observation boundary.',
            'defined': len(selected), 'hit': len(selected), 'unhit': [],
            'cells': dict.fromkeys(sorted(selected), 1), 'runs': selected}


def experiments(record: dict) -> dict:
    """Check source-bound SV measurements; never simulate CPU behavior here."""
    import re
    manifest = advanced.read_manifest(13)
    observed = {}; sources = {}; runs = {}
    for run in manifest['runs']:
        if run['tier'] not in ('decode-ablation', 'capacity') or run.get('standalone_fatal'):
            continue
        accepted, bound, text = q.validate_canonical(13, manifest, run['name'])
        for inventory in (bound, accepted.get('runner_hashes', {})):
            for path, value in inventory.items():
                require(path not in sources or sources[path] == value,
                        'experiment mixes different source snapshots: '+path)
                sources[path] = value
        runs[run['name']] = accepted
        prefix = 'CPU13_EXPERIMENT ' if run['tier'] == 'decode-ablation' else 'CPU13_CAPACITY '
        rows = []
        for line in text.splitlines():
            if not line.startswith(prefix):
                continue
            fields = line[len(prefix):].split()
            require(all(re.fullmatch(r'[a-zA-Z0-9_]+=[0-9]+', x) for x in fields), 'malformed experiment record')
            pairs = [x.split('=', 1) for x in fields]
            require(len(pairs) == len({x[0] for x in pairs}), 'duplicate experiment field')
            row = {k: int(v) for k, v in pairs}
            if run['tier'] == 'decode-ablation':
                aliases = {'opcache_sets':'sets','opcache_ways':'ways','decoded':'decoded_operations',
                    'fresh':'fresh_operations','hit':'hit_operations','decoder_cycles':'decoder_active_cycles',
                    'decoder_lanes':'decoder_active_lanes','switches':'source_switches',
                    'switch_bubbles':'source_switch_bubbles','fills':'fill_installs','rejects':'fill_rejects'}
                require(set(aliases) <= row.keys() and not (set(aliases.values()) & row.keys()),
                        'ambiguous or missing original ablation metric labels')
                row = {aliases.get(k,k):v for k,v in row.items()}
            required_fields = {'mode','sets','ways','cycles','retirement_records','architectural_instructions',
                'allocated_original_operations','issued_original_operations','execution_requests','fused_executions',
                'ordinary_execution_requests','memory_execution_requests','decoded_operations','fresh_operations','hit_operations',
                'decoder_active_cycles','decoder_active_lanes','source_switches','source_switch_bubbles','occupancy',
                'valid_slots','fragmented_slots','fill_installs','fill_rejects','seed'}
            require(required_fields <= row.keys(), 'experiment omits a required architecture/activity/storage measurement')
            require(all(row[k] > 0 for k in ('cycles','retirement_records','architectural_instructions',
                    'issued_original_operations','execution_requests','decoded_operations','decoder_active_cycles','decoder_active_lanes')),
                    'vacuous architectural/activity experiment')
            require(row['issued_original_operations'] <= row['allocated_original_operations'], 'issue count exceeds allocated originals')
            require(row['valid_slots'] + row['fragmented_slots'] == 4*row['occupancy'], 'reported storage slots do not conserve whole-group capacity')
            require(row['mode'] in range(4), 'invalid ablation mode')
            require(row['issued_original_operations'] == row['ordinary_execution_requests'] + row['memory_execution_requests'] + 2*row['fused_executions'],
                    'architectural issue and actual execution accounting disagree')
            require(row['execution_requests'] == row['ordinary_execution_requests'] + row['memory_execution_requests'] + row['fused_executions'],
                    'execution request count omits an actual unit')
            require(row['decoded_operations'] == row['fresh_operations'] + row['hit_operations'], 'decoded-source count does not conserve accepted operations')
            require(row['source_switch_bubbles'] == 0, 'combinational source handoff reported hidden bubbles')
            if not row['mode'] & 1:
                require(row['fused_executions'] == 0, 'disabled fusion executed a pair')
            if not row['mode'] & 2:
                require(row['hit_operations'] == 0, 'disabled decoded cache supplied an operation')
            rows.append(row)
        require(rows, 'empty measured experiment: '+run['name'])
        if run['tier'] == 'decode-ablation':
            keys = [(r['profile'], r['mode'], r['step'], r['latency']) for r in rows]
            wanted = {(p,m,s,l) for p in range(10) for m in range(4) for s in range(2) for l in (0,7)}
            require(len(keys) == len(set(keys)) and set(keys) == wanted, 'four-mode architectural measurement product incomplete')
        else:
            keys = [(r['groups'], r['alignment'], r['mode']) for r in rows]
            wanted = {(g,a,m) for g in (4,8,12) for a in (0,2,4,6) for m in range(4)}
            require(len(keys) == len(set(keys)) and set(keys) == wanted, 'default-capacity loop-size/alignment/four-mode product incomplete')
            for row in rows:
                require((row['sets'], row['ways']) == (4,2), 'capacity sweep does not use the declared default hardware')
                require(row['body_bytes'] == row['groups']*14 and row['body_instructions'] == row['groups']*4 and row['iterations'] == 24,
                        'capacity sweep changed its independent original-instruction workload')
                require(row['observed_groups'] == row['full_groups'] + row['partial_groups'] and row['observed_groups'] > 0,
                        'observed full/partial group inventory incomplete')
                require(sum(row[f'set{i}_groups'] for i in range(4)) == row['observed_groups'], 'per-set observed group inventory incomplete')
                require(0 <= row['max_occupancy'] <= 8 and 0 <= row['max_valid_slots'] <= 32 and 0 <= row['max_fragmented_slots'] <= 32,
                        'capacity maxima exceed physical whole-group geometry')
                require(row['loop_hit_operations'] + row['loop_fresh_operations'] > 0, 'empty measured loop decode activity')
        observed[run['name']] = rows
    require(any(manifest['tiers'][r['tier']]['top'] == 'cpu13_capacity_tb' for r in manifest['runs']),
            'default-capacity loop-size/alignment experiment is absent')
    sources[q.relative(THIS)] = q.digest(THIS)
    cells = {name+':'+str(i): 1 for name, rows in observed.items() for i in range(len(rows))}
    return {'schema_version': 1, 'cpu': 13, 'status': 'pass', 'source_hashes': sources,
            'scope': 'Source-bound actual-core four-mode equivalence and separately reported default-capacity loop-size/alignment activity measurements; no physical energy claim.',
            'defined': len(cells), 'hit': len(cells), 'unhit': [], 'cells': cells, 'observations': observed, 'runs': runs}


def fusion_smoke_guards() -> tuple[dict, str]:
    """Require already executed per-program guard controls; never simulate here."""
    path = ROOT/'cores/cpu13/verification/evidence/fusion-smoke-guards.json'
    checksum = q.digest(path)
    subprocess.run([sys.executable, str(ROOT/'tools/test-cpu13-fusion-smoke.py'), '--validate'],
                   cwd=ROOT, check=True, timeout=300)
    record = q.load(path)
    require(q.digest(path) == checksum, 'fusion smoke guard certificate changed during validation')
    require(record.get('schema_version') == 1 and record.get('cpu') == 13 and
            record.get('status') == 'pass' and record.get('positive_runs') == 8 and
            record.get('positive_programs') == 16 and record.get('expected_guard_failures') == 8,
            'all eight smoke controls, sixteen programs and eight exact fusion guard rejections are mandatory')
    require(isinstance(record.get('source_hashes'), dict) and record['source_hashes'],
            'fusion smoke guard source identities are missing')
    return record, checksum


def records() -> tuple[dict[str, dict], dict[str, str]]:
    folder = 'cores/cpu13/verification'
    all_runs = campaign(13)
    output = {f'{folder}/evidence/canonical-campaign.json': all_runs}
    bindings = {}
    for rid, certificate in q.matrices(13).items():
        name = f'{folder}/evidence/matrix-{rid.split("-")[1]}.json'
        output[name], bindings[rid] = certificate, name
    output[f'{folder}/evidence/inherited.json'] = inherited(all_runs)
    output[f'{folder}/evidence/checker-negatives.json'] = negatives(all_runs)
    output[f'{folder}/evidence/decode-experiments.json'] = experiments(all_runs)
    guards, guard_digest = fusion_smoke_guards()
    subprocess.run([sys.executable, str(ROOT/f'{folder}/formal/run.py'), '--validate'],
                   cwd=ROOT, check=True, timeout=300)
    proof = q.load(ROOT/f'{folder}/formal/evidence.json')
    cases = q.load(ROOT/f'{folder}/formal/cases.json')['cases']
    require(proof.get('kind') == 'actual_rtl_bounded_formal' and proof.get('status') == 'pass' and
            proof.get('safety_cases') == len(cases) and proof.get('reached_covers') == sum(c['covers'] for c in cases) and
            len(cases) >= 14 and proof.get('reached_covers', 0) >= 84,
            'all original actual-RTL safety cases and reachability covers are mandatory')
    sources = dict(all_runs['source_hashes']); cells = {}
    for name, certificate in output.items():
        for path, value in certificate['source_hashes'].items():
            require(path not in sources or sources[path] == value, 'mixed qualification source snapshots')
            sources[path] = value
        cells[name] = 1
    for path, value in proof['source_hashes'].items():
        require(path not in sources or sources[path] == value, 'simulation/formal source snapshot collision: '+path)
        sources[path] = value
    for path, value in guards['source_hashes'].items():
        require(path not in sources or sources[path] == value,
                'simulation/fusion-smoke source snapshot collision: '+path)
        sources[path] = value
    guard_path = f'{folder}/evidence/fusion-smoke-guards.json'
    require(guard_path not in sources or sources[guard_path] == guard_digest,
            'fusion smoke guard certificate identity collision')
    sources[guard_path] = guard_digest
    sources[f'{folder}/formal/evidence.json'] = q.digest(ROOT/f'{folder}/formal/evidence.json')
    sources[q.relative(THIS)] = q.digest(THIS)
    cells['actual_rtl_formal'] = 1
    cells['fusion_smoke_nonvacuity'] = 1
    gate = f'{folder}/evidence/graduation.json'
    output[gate] = {'schema_version': 1, 'cpu': 13, 'status': 'pass', 'source_hashes': sources,
        'scope': 'Complete declared CPU13 finite curriculum obligations, inherited campaigns, original UVM bins, checker controls, per-program fusion nonvacuity guards, all actual-RTL bounded proofs and four-mode measurements. General verification closure is not claimed.',
        'defined': len(cells), 'hit': len(cells), 'unhit': [], 'cells': cells,
        'canonical_outcomes': all_runs['defined'], 'positive_runs': all_runs['positive_runs'],
        'checker_negatives': all_runs['checker_negatives'], 'safety_cases': proof['safety_cases'],
        'reached_covers': proof['reached_covers'], 'fusion_smoke_programs': guards['positive_programs'],
        'fusion_guard_negatives': guards['expected_guard_failures'], 'optional_disabled': ['CPU13-V008']}
    bindings['CPU13-G001'] = gate
    for path, value in sources.items():
        require(q.digest(q.local(path)) == value, 'qualification input changed during validation: '+path)
    return output, bindings


def bind(output: dict[str, dict], bindings: dict[str, str]) -> dict:
    q.baseline(13, advanced.read_manifest(13))
    document = q.load(ROOT/'cores/cpu13/verification/requirements.json')
    excluded = {r['id'] for r in document['requirements'] if r['status'] == 'not_applicable'}
    require(excluded == {'CPU13-V008'}, 'only the original conditional packing requirement may be excluded')
    require({r['id'] for r in document['requirements'] if r['status'] != 'not_applicable'} == set(bindings),
            'all original applicable requirements must be bound')
    for row in document['requirements']:
        if row['id'] not in bindings:
            continue
        path = bindings[row['id']]; certificate = output[path]
        require(not row['required_interactions'] or row['required_interactions'] == [certificate.get('interaction')],
                'certificate does not bind this exact original interaction: '+row['id'])
        cells = sorted(certificate['cells'])
        row.update(status='checked', open=[], evidence=[{'kind':'coverage','path':path,
            'detail':'Freshly recomputed source-bound canonical execution and complete declared finite interaction/proof/measurement gates.'}],
            interaction_evidence=[{'interaction':item,'path':path,'required_cells':cells,'hit_cells':cells}
                                  for item in row['required_interactions']])
    return document


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--write', action='store_true')
    parser.add_argument('--bind', action='store_true')
    args = parser.parse_args()
    try:
        require(not args.bind or args.write, '--bind requires --write')
        output, bindings = records()
        document = bind(output, bindings)
        for path, record in output.items():
            if args.write:
                q.write_record(ROOT/path, record)
            else:
                require(q.load(ROOT/path) == record, 'stored certificate differs from fresh execution: '+path)
        target = ROOT/'cores/cpu13/verification/requirements.json'
        if args.bind:
            q.write_record(target, document)
        elif not args.write:
            require(q.load(target) == document, 'requirement ledger differs from freshly validated bindings')
        result = output['cores/cpu13/verification/evidence/graduation.json']
        print('CPU13_GRADUATION_PASS '+ ' '.join(f'{k}={result[k]}' for k in
              ('canonical_outcomes','positive_runs','checker_negatives','safety_cases','reached_covers')))
        return 0
    except (EvidenceError, OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as exc:
        print('FAIL CPU13 qualification: '+str(exc), file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
