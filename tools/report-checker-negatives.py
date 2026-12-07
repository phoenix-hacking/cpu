#!/usr/bin/env python3
"""Record exact, executed checker-negative graduation obligations.

This records observer/checker experiments, never an unexecuted RTL mutant.
Each observation negative has a passing unmutated run of the same binary.
CPU2 uses its separate real, isolated RTL priority/kill mutation campaign.
CPU7 also requires exact architectural equivalence under an actually compiled
wrong RTL predictor. CPU9 requires the actual missing-lifetime RTL experiment.
CPU11/12 use their own G002 checker gate; earlier stages use G003.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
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
    2: [],  # Actual isolated RTL experiments; see extract_cpu2().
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
    7: [
        ('saved_history_index', 'cpu07_saved_history_mutation_test-seed-1',
         'CPU07_PREDICTOR_CONTEXT', 'cpu07_smoke_test-seed-1'),
    ],
    8: [
        ('out_of_order_architectural_write', 'early-write-mutation',
         'CPU08_UNIT_PRECISE_STATE', 'unit-seed-1'),
        ('stale_completion_after_slot_reuse', 'stale-completion-mutation',
         'CPU08_UNIT_ORDERED_VALUE', 'unit-seed-1'),
    ],
    9: [
        ('premature_map_clear', 'map-clear-unit-checker-negative', 'CPU09_MAP_CLEAR', 'unit-seed-1'),
    ],
    10: [
        ('premature_old_value_reuse', 'lifetime-unit-checker-negative',
         'CPU10_LIFETIME', 'unit-seed-1'),
        ('free_list_snapshot_leak', 'recovery-leak-unit-checker-negative',
         'CPU10_RECOVERY_LEAK', 'unit-seed-1'),
    ],
    11: [
        ('architectural_retirement_value', 'arch-checker-negative', 'CPU11_ARCH_VALUE', 'versions-seed-1'),
        ('producer_source_value', 'source-checker-negative', 'CPU11_SOURCE_VALUE', 'versions-seed-1'),
        ('youngest_byte_age', 'byte_age-checker-negative', 'CPU11_BYTE_AGE', 'byte_forward-p1-seed-1'),
        ('replay_cutoff', 'replay-checker-negative', 'CPU11_REPLAY_CUTOFF', 'violation-p1-seed-1'),
        ('per_byte_overlap', 'byte-overlap-unit-negative', 'CPU11_LSQ_OVERLAP', 'lsq-seed-1'),
        ('store_set_lifetime', 'lfst-lifetime-unit-negative', 'CPU11_LSQ_LFST_LIFETIME', 'lsq-seed-1'),
        ('physical_register_lifetime', 'lifetime-unit-negative', 'CPU11_BACKEND_LIFETIME', 'unit-seed-1'),
        ('recovery_free_list', 'recovery-leak-unit-negative', 'CPU11_BACKEND_RECOVERY_LEAK', 'unit-seed-1'),
        ('matrix_byte_overlap', 'memory-matrix-overlap-negative', 'CPU11_LSQ_OVERLAP', 'memory-matrix-seed-1'),
        ('matrix_waiter_identity', 'cache-matrix-waiter-negative', 'CPU11_CACHE_MATRIX_WAITER', 'cache-matrix-seed-1'),
        ('matrix_recovery_free_list', 'backend-matrix-recovery-negative', 'CPU11_BACKEND_RECOVERY_LEAK', 'backend-matrix-seed-1'),
        ('matrix_dirty_owner_value', 'coherence-matrix-dirty-negative', 'CPU11_COHERENCE_MATRIX_VALUE', 'coherence-matrix-seed-1'),
        ('matrix_committed_reset_obligation', 'reset-matrix-obligation-negative', 'CPU11_RESET_COMMITTED_OBLIGATION', 'reset-matrix-seed-1'),
        ('matrix_serial_head_authorization', 'serial-matrix-head-negative', 'CPU11_SERIAL_HEAD_AUTHORIZATION', 'serial-matrix-seed-1'),
        ('matrix_reset_requires_quiescence', 'warm-reset-matrix-protocol-negative', 'CPU11_RESET_REQUIRES_QUIESCE', 'warm-reset-matrix-seed-1'),
    ],
    12: [
        ('architectural_retirement_value', 'arch-checker-negative', 'CPU12_ARCH_VALUE', 'versions-seed-1'),
        ('producer_source_value', 'source-checker-negative', 'CPU12_SOURCE_VALUE', 'versions-seed-1'),
        ('youngest_byte_age', 'byte_age-checker-negative', 'CPU12_BYTE_AGE', 'byte_forward-p1-seed-1'),
        ('replay_cutoff', 'replay-checker-negative', 'CPU12_REPLAY_CUTOFF', 'violation-p1-seed-1'),
        ('integrated_ftq_lifetime', 'ftq-checker-negative', 'CPU12_FTQ_REUSE', 'wide_versions-seed-1'),
        ('per_byte_overlap', 'byte-overlap-unit-negative', 'CPU11_LSQ_OVERLAP', 'lsq-seed-1'),
        ('store_set_lifetime', 'lfst-lifetime-unit-negative', 'CPU11_LSQ_LFST_LIFETIME', 'lsq-seed-1'),
        ('physical_register_lifetime', 'lifetime-unit-negative', 'CPU11_BACKEND_LIFETIME', 'unit-seed-1'),
        ('recovery_free_list', 'recovery-leak-unit-negative', 'CPU11_BACKEND_RECOVERY_LEAK', 'unit-seed-1'),
        ('early_ftq_reuse', 'early-ftq-reuse-negative', 'FRONT_FTQ_EARLY_REUSE', 'frontend-directed'),
        ('obsolete_refill', 'obsolete-refill-negative', 'FRONT_OBSOLETE_REFILL', 'frontend-directed'),
        ('matrix_predictor_metadata', 'predictor-matrix-negative-metadata', 'PREDICTOR_LOOKUP_METADATA', 'predictor-matrix-seed-1'),
        ('matrix_predictor_restore', 'predictor-matrix-negative-restore', 'PREDICTOR_MATRIX_RESTORE', 'predictor-matrix-seed-1'),
        ('matrix_aligned_bytes', 'matrix-byte-negative', 'CPU12_LAYOUT_ALIGNED_BYTES', 'align-branch-matrix-seed-1'),
        ('matrix_prefetch_controller', 'matrix-control-negative', 'CPU12_CONTROL_TRANSITION', 'frontend-control-matrix-seed-1'),
        ('matrix_frontend_checkpoint_mapping', 'matrix-mapping-negative', 'CPU12_FRONTEND_CHECKPOINT_MAPPING', 'frontend-mapping-matrix-seed-1'),
        ('matrix_frontend_arbitration', 'matrix-arbitration-negative', 'CPU12_ARBITRATION_OFFER', 'frontend-arbitration-matrix-seed-1'),
        ('matrix_backing_lookup_owner', 'matrix-lookup-negative', 'CPU12_BACKING_ACCEPTED_LOOKUP_OWNER', 'frontend-reset-matrix-seed-1'),
    ],
}
GATE_IDS = {**{cpu: f'CPU{cpu:02d}-G003' for cpu in range(1, 11)},
            11: 'CPU11-G002', 12: 'CPU12-G002'}


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def relative(path: Path) -> str:
    return path.relative_to(ROOT).as_posix()


def check_negative_log(text: str, cpu: int, fatal: str, uvm: bool) -> None:
    # CPU12 also compiles inherited LSQ/backend units whose exact checker IDs
    # and positive markers retain CPU11 names. Reject any CPU success banner.
    if re.search(r'\[CPU\d{2}_CHECKED\]|\bCPU\d{2}_[A-Z_]*PASS\b|\bPASS CPU\d{1,2}\b', text):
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


def extract_cpu2() -> dict:
    """Require the actual compiled mutants, their logs and current baseline."""
    from suite_log import validate_suite_log
    spec = importlib.util.spec_from_file_location('cpu02_mutations', ROOT / 'tools/check-cpu02-mutations.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    report_path = ROOT / 'build/cpu02/results/rtl-mutations.json'
    report = json.loads(report_path.read_text())
    if (report.get('status') != 'passed' or report.get('mutations_detected') != 2 or
            report.get('mutations_attempted') != 2 or not report.get('production_sources_unchanged')):
        raise EvidenceError('CPU2 requires the clean baseline and both actual isolated RTL mutants')
    sources = {**report['source_sha256'], **report['runner_sha256']}
    if set(report['runner_sha256']) != {'tools/check-cpu02-mutations.py', 'tools/suite_log.py'}:
        raise EvidenceError('CPU2 mutation runner snapshot is incomplete')
    for name, value in sources.items():
        if digest(ROOT / name) != value:
            raise EvidenceError(f'CPU2 mutation evidence is stale for {name}')
    if set(report['source_sha256']) != set(module.SOURCES):
        raise EvidenceError('CPU2 mutation source snapshot is incomplete')
    cases = report['cases']
    if [case['id'] for case in cases] != ['baseline', *[m['id'] for m in module.MUTATIONS]]:
        raise EvidenceError('CPU2 mutation case list is incomplete or reordered')
    original = (ROOT / 'cores/cpu02/rtl/cpu02_core.sv').read_text()
    cells = {}
    experiments = []
    for case, mutation in zip(cases, [None, *module.MUTATIONS]):
        for path_field, hash_field in [('binary', 'binary_sha256'),
                                      ('build_log', 'build_log_sha256'),
                                      ('run_log', 'run_log_sha256'),
                                      ('compiled_core', 'compiled_core_sha256')]:
            path = (ROOT / case[path_field]).resolve()
            if not path.is_relative_to(ROOT) or digest(path) != case[hash_field]:
                raise EvidenceError(f"CPU2 {case['id']}: stale or invalid {path_field}")
        if case['build_exit_code'] != 0:
            raise EvidenceError('CPU2 failed compilation is not mutation detection')
        text = (ROOT / case['run_log']).read_text()
        if not text.startswith('COMMAND ' + json.dumps(case['run_command']) + '\n'):
            raise EvidenceError('CPU2 recorded execution command differs from its hashed log')
        if not (ROOT / case['build_log']).read_text().startswith('COMMAND ' + json.dumps(case['build_command']) + '\n'):
            raise EvidenceError('CPU2 recorded compiler command differs from its hashed log')
        if mutation is None:
            if case['status'] != 'passed' or case['run_exit_code'] != 0:
                raise EvidenceError('CPU2 unmutated baseline did not pass')
            validate_suite_log('cpu02', 'fast', text)
            expected_core = original
        else:
            if (original.count(mutation['before']) != 1 or case['status'] != 'detected' or
                    case['run_exit_code'] != 1 or case.get('fatal_records') != 1 or
                    case['checker_marker'] not in mutation['markers']):
                raise EvidenceError(f"CPU2 {case['id']}: missing exact RTL-mutation rejection")
            expected_core = original.replace(mutation['before'], mutation['after'], 1)
            check_negative_log(text, 2, case['checker_marker'], False)
            cell = f"{case['id']}:actual_rtl_mutation"
            cells[cell] = 1
            experiments.append({'experiment': case['id'], 'cell': cell,
                                'fatal': case['checker_marker'], 'actual_fatal_records': 1,
                                'negative': case, 'positive': cases[0]})
        if (ROOT / case['compiled_core']).read_text() != expected_core:
            raise EvidenceError(f"CPU2 {case['id']}: compiled copy differs from the exact reviewed mutation")
    positive_log = ROOT / 'build/cpu02/results/fast-seed-1.log'
    positive = validate_run(positive_log)
    if positive['result'] != 'pass' or positive['cpu'] != 2:
        raise EvidenceError('CPU2 current canonical standalone baseline must also pass')
    script = Path(__file__).resolve()
    sources[relative(script)] = digest(script)
    sources['cores/cpu02/verification.md'] = digest(ROOT / 'cores/cpu02/verification.md')
    sources[relative(report_path)] = digest(report_path)
    for case in cases:
        for key in ('binary', 'build_log', 'run_log', 'compiled_core'):
            sources[case[key]] = case[key + '_sha256']
    return {'schema_version': 1, 'cpu': 2, 'status': 'pass',
            'scope': 'Actual isolated forwarding-priority and kill-versus-stall RTL mutants, unchanged production sources, clean independently checked baseline, and exact intended checker rejections.',
            'source_hashes': sources, 'defined': len(cells), 'hit': len(cells),
            'unhit': [], 'cells': cells, 'experiments': experiments,
            'mutation_report': relative(report_path), 'mutation_report_sha256': digest(report_path),
            'canonical_positive': relative(Path(str(positive_log) + '.run.json')),
            'reproduce': 'make fast-regress rtl-mutation CPU=2; python3 tools/report-checker-negatives.py --cpu 2'}


def validate_declared_experiments(cpu: int, manifest: dict) -> None:
    """Check every explicit control mapping before reading executed evidence."""
    declared = {row['name']: row for row in manifest['runs']}
    if len(declared) != len(manifest['runs']):
        raise EvidenceError(f'CPU{cpu}: duplicate declared run names')
    negatives = {name for name, row in declared.items()
                 if row.get('fatal_id') or row.get('standalone_fatal')}
    if negatives != {row[1] for row in EXPERIMENTS[cpu]}:
        raise EvidenceError(f'CPU{cpu}: declared checker negatives and explicit gate mapping differ')
    for _, negative_name, fatal, positive_name in EXPERIMENTS[cpu]:
        if positive_name not in declared:
            raise EvidenceError(f'CPU{cpu}: missing declared positive control {positive_name}')
        negative, positive = declared[negative_name], declared[positive_name]
        if (negative.get('fatal_id', negative.get('standalone_fatal')) != fatal or
                negative['tier'] != positive['tier'] or positive_name in negatives):
            raise EvidenceError(f'CPU{cpu}: checker mapping differs from its declared fatal/tier/positive control')


def extract_observations(cpu: int) -> dict:
    directory = ROOT / ('build' if cpu == 1 else f'build/cpu{cpu:02d}')
    sources: dict[str, str] = {}
    cells = {}
    rows = []
    if cpu in (11, 12):
        manifest = json.loads((ROOT / f'cores/cpu{cpu:02d}/verification/sources.json').read_text())
        validate_declared_experiments(cpu, manifest)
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


def extract(cpu: int) -> dict:
    if cpu == 2:
        return extract_cpu2()
    data = extract_observations(cpu)
    if cpu == 9:
        spec = importlib.util.spec_from_file_location('cpu09_generation', ROOT / 'tools/check-cpu09-generation.py')
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        path = ROOT / 'build/cpu09/results/generation-mutation.json'
        report = module.validate_report(json.loads(path.read_text()))
        positive_log = ROOT / 'build/cpu09/results/unit-small-seed-1.log'
        positive = validate_run(positive_log)
        if positive['cpu'] != 9 or positive['result'] != 'pass':
            raise EvidenceError('CPU9 requires its current canonical tiny-backend baseline')
        sources = data['source_hashes']
        for name, value in {**report['source_sha256'], **report['runner_sha256']}.items():
            if name in sources and sources[name] != value:
                raise EvidenceError('CPU9 ownership and checker experiments used different source snapshots')
            sources[name] = value
        sources[relative(path)] = digest(path)
        for case in report['cases']:
            for key in ('binary', 'build_log', 'run_log', 'compiled_backend'):
                sources[case[key]] = case[key + '_sha256']
        data['cells']['missing_lifetime_comparison:actual_rtl_mutation'] = 1
        data.update(defined=len(data['cells']), hit=len(data['cells']),
                    scope='Premature-map-clear checker rejection plus actual isolated slot-only RTL mutation: '
                          'an old completion meets a different accepted, incomplete owner at the same physical '
                          'ROB slot and is rejected by the unmodified ordinary version-ledger checker.',
                    mutation_report=relative(path), mutation_report_sha256=digest(path),
                    canonical_positive=relative(Path(str(positive_log) + '.run.json')),
                    reproduce='make generation-mutation unit-test CPU=9; '
                              'python3 tools/report-checker-negatives.py --cpu 9')
        return data
    if cpu != 7:
        return data
    spec = importlib.util.spec_from_file_location('cpu07_prediction', ROOT / 'tools/check-cpu07-prediction.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    path = ROOT / 'build/cpu07/results/wrong-predictor.json'
    report = module.validate_report(json.loads(path.read_text()))
    positive_log = ROOT / 'build/cpu07/results/fast-seed-1.log'
    positive = validate_run(positive_log)
    if positive['cpu'] != 7 or positive['result'] != 'pass':
        raise EvidenceError('CPU7 requires its current canonical architectural baseline')
    sources = data['source_hashes']
    for name, value in {**report['source_sha256'], **report['runner_sha256']}.items():
        if name in sources and sources[name] != value:
            raise EvidenceError('CPU7 predictor and checker experiments used different source snapshots')
        sources[name] = value
    sources[relative(path)] = digest(path)
    for variant in report['variants']:
        for key in ('binary', 'build_log', 'run_log', 'compiled_predictor'):
            sources[variant[key]] = variant[key + '_sha256']
        for transcript in variant['transcripts'].values():
            sources[transcript['path']] = transcript['sha256']
    data['cells']['deliberately_wrong_predictor:exact_architectural_equivalence'] = 1
    data.update(defined=len(data['cells']), hit=len(data['cells']),
                scope='Saved-history checker rejection plus actual isolated wrong-predictor RTL execution: '
                      '72 exact per-hart/case architectural streams and 36 coherent memory snapshots agree '
                      'with the clean real-CPU baseline, with additional observed recovery in all 32 enabled cases.',
                mutation_report=relative(path), mutation_report_sha256=digest(path),
                canonical_positive=relative(Path(str(positive_log) + '.run.json')),
                reproduce='make predictor-mutation fast-regress uvm-regress CPU=7; '
                          'python3 tools/report-checker-negatives.py --cpu 7')
    return data


def record(cpu: int, close: bool) -> None:
    data = extract(cpu)
    destination = ROOT / f'cores/cpu{cpu:02d}/verification/evidence/checker-negatives.json'
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text(json.dumps(data, indent=2, sort_keys=True) + '\n')
    if close:
        path = ROOT / f'cores/cpu{cpu:02d}/verification/requirements.json'
        document = json.loads(path.read_text())
        row = next(item for item in document['requirements'] if item['id'] == GATE_IDS[cpu])
        evidence = {}
        if cpu in (2, 7, 9):
            evidence[data['canonical_positive']] = {
                'kind': 'run', 'path': data['canonical_positive'], 'result': 'pass',
                'detail': 'Current canonical standalone baseline passes independently decoded architectural and side-effect checks; actual isolated mutation binaries, exact checked outcomes and transcripts are hashed and validated in the cell record.',
            }
        if cpu != 2:
            for experiment in data['experiments']:
                for kind in ('negative', 'positive'):
                    run = experiment[kind]
                    evidence[run['run_provenance']] = {
                        'kind': 'run', 'path': run['run_provenance'], 'result': run['result'],
                        'detail': f"{experiment['experiment']}: {'exact ' + experiment['fatal'] + ' rejection' if kind == 'negative' else 'passing unmutated counterpart'}; validated current-source provenance and the same compiled binary.",
                    }
        row['evidence'] = [*evidence.values(), {
            'kind': 'coverage', 'path': relative(destination),
            'detail': 'Every named mandatory checker negative observed exactly one intended fatal, no positive completion and no negative-run coverage, with a passing unmutated counterpart. CPU2/9 additionally require actual isolated RTL mutations; CPU7 requires exact architectural equivalence under its real wrong-predictor RTL experiment.',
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
          f"{GATE_IDS[cpu]} {'updated to checked' if close else 'status unchanged'}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cpu', type=int, choices=sorted(EXPERIMENTS), action='append', required=True)
    parser.add_argument('--close-gate', action='store_true', help='close only the mapped stage checker gate after every exact experiment validates')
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
