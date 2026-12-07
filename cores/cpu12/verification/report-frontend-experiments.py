#!/usr/bin/env python3
"""Recompute matched CPU12 architectural/performance and predictor observations.

All reference execution and predictor checks run in SystemVerilog. This script
only validates canonical provenance, compares complete emitted states, and
calculates ratios from checked hardware observations.
"""
from __future__ import annotations
import argparse
import hashlib
import itertools
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / 'tools'))
from evidence import EvidenceError, validate_run
import advanced
SCRIPT = Path(__file__).resolve()
OUTPUT = ROOT / 'cores/cpu12/verification/evidence/frontend-experiments.json'
PROFILES = (8, 15, 16, 19, 21, 25, 26, 28)
SEEDS = (1, 42)
LATENCIES = (0, 7, 31)
PREDICTOR_TRACES = {
    '0': 'alternating conditional', '1': 'seven-taken/one-not-taken loop',
    '2': 'always-taken conditional', '3': 'fixed xorshift conditional',
    '4': 'eight-context indirect', '5': '65-context indirect',
    '6': 'four colliding direct-branch PCs', '7': 'alternating call and return',
}
MEASUREMENT_FIELDS = set('profile variant ftq prefetch prediction latency seed cycles retired frontend_empty ftq_stalls max_ftq requests prefetch_requests useful late drops recoveries overrides btb_hits tagged_hits provider0 provider1 provider2 provider3 allocations aging lookups'.split())
INTERACTIONS = ('FTQ depth sweep', 'cache latency sweep', 'prediction disabled/enabled',
                'prefetch disabled/enabled', 'same workload and memory timing')


def require(value, message):
    if not value:
        raise EvidenceError(message)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def relative(path):
    return str(path.relative_to(ROOT))


def fields(line):
    answer = {}
    for token in line.split():
        require('=' in token, f'malformed field {token[:100]}')
        key, value = token.split('=', 1)
        require(key not in answer, f'duplicate field {key}')
        answer[key] = value
    return answer


def numeric(line):
    row = fields(line)
    require(all(re.fullmatch(r'[0-9]+', value) for value in row.values()), 'noninteger measurement')
    return {key: int(value) for key, value in row.items()}


def capture(log, tier, name, args, source_hashes):
    manifest = advanced.read_manifest(12)
    configured = next((r for r in manifest['runs'] if r['name'] == name), None)
    require(configured is not None and configured['tier'] == tier and configured.get('args', []) == args,
            f'{name}: experiment is not a declared canonical command')
    binary = advanced.binary_path(12, tier, manifest['tiers'][tier])
    command, coverage = advanced.run_command(manifest, configured, binary)
    sidecar = validate_run(log, binary=binary, coverage=coverage)
    require(sidecar['cpu'] == 12 and sidecar['tier'] == tier and sidecar['result'] == 'pass',
            f'{name}: requires positive CPU12 {tier} provenance')
    require(sidecar['command'] == command, f'{name}: wrong exact canonical command')
    advanced.validate_log(manifest, configured, log.read_text())
    build_path = ROOT / sidecar['build_manifest']
    build = json.loads(build_path.read_text())
    for path, checksum in build['inputs']['source_hashes'].items():
        require(path not in source_hashes or source_hashes[path] == checksum,
                f'inconsistent source snapshots for {path}')
        source_hashes[path] = checksum
    provenance = Path(str(log) + '.run.json')
    return {'tier': tier, 'name': name, 'log': relative(log), 'log_sha256': digest(log),
            'run_provenance': relative(provenance), 'run_provenance_sha256': digest(provenance),
            'build_manifest': relative(build_path), 'build_manifest_sha256': digest(build_path),
            'input_fingerprint': sidecar['input_fingerprint'], 'build_fingerprint': sidecar['build_fingerprint'],
            'binary_sha256': sidecar['binary_sha256'], 'runner_hashes': sidecar['runner_hashes'],
            'command': sidecar['command']}


def architecture(line):
    row = fields(line)
    require(set(row) == {'profile', 'variant', 'prediction', 'latency', 'pc', 'order', 'csr', 'registers'},
            'incomplete architectural snapshot')
    key = tuple(int(row[k]) for k in ('profile', 'prediction', 'latency'))
    require(row['variant'] == '0', 'nonmatching architectural workload variant')
    for name in ('pc', 'order', 'csr'):
        require(re.fullmatch(r'[0-9a-f]+', row[name]), f'malformed {name}')
    registers = row['registers'].split(',')
    require(registers[-1] == '' and len(registers) == 33, 'snapshot must contain all 32 integer/FP register pairs')
    require(all(re.fullmatch(r'[0-9a-f]{16}:[0-9a-f]{16}', item) for item in registers[:-1]), 'bad register pair')
    return key, {k: row[k] for k in ('pc', 'order', 'csr', 'registers')}


def memory(line):
    row = fields(line)
    require(set(row) == {'profile', 'variant', 'prediction', 'latency', 'bytes'}, 'incomplete memory snapshot')
    require(row['variant'] == '0', 'nonmatching memory workload variant')
    key = tuple(int(row[k]) for k in ('profile', 'prediction', 'latency'))
    items = row['bytes'].split(',')
    require(items[-1] == '' and len(items) > 1, 'empty memory snapshot')
    result = {}
    for item in items[:-1]:
        require(re.fullmatch(r'[0-9a-f]{16}:[0-9a-f]{2}', item), f'bad memory byte {item}')
        address, value = item.split(':')
        require(address not in result, f'duplicate architectural byte {address}')
        result[address] = value
    return key, result


def recompute():
    manifest_path = ROOT / 'cores/cpu12/verification/sources.json'
    manifest = json.loads(manifest_path.read_text())
    inventory = {r['name']: r for r in manifest['runs']}
    require(len(inventory) == len(manifest['runs']), 'duplicate canonical run name')
    expected = set(itertools.product(PROFILES, (0, 1), LATENCIES))
    source_hashes, runs, measurements, snapshots = {}, {}, {}, {}
    for ftq, prefetch, seed in itertools.product((2, 8), (0, 1), SEEDS):
        tier = f'ablation-ftq{ftq}-pf{prefetch}'
        name = f'{tier}-seed-{seed}'
        args = [f'+SEED={seed}']
        require(manifest['tiers'][tier]['parameters'] == {'FTQ': ftq, 'PREFETCH': prefetch}, f'{tier}: configuration changed')
        require(inventory.get(name) == {'name': name, 'tier': tier, 'args': args}, f'{name}: canonical command changed')
        log = ROOT / f'build/cpu12/results/{name}.log'
        runs[name] = capture(log, tier, name, args, source_hashes)
        observed, arch, mem = {}, {}, {}
        for line in log.read_text().splitlines():
            if line.startswith('CPU12_EXPERIMENT '):
                row = numeric(line.partition(' ')[2])
                require(set(row) == MEASUREMENT_FIELDS, f'{name}: missing or unexpected measurement fields')
                key = tuple(row[k] for k in ('profile', 'prediction', 'latency'))
                require(key not in observed, f'{name}: duplicate measured tuple {key}')
                require(row['ftq'] == ftq and row['prefetch'] == prefetch and row['seed'] == seed and row['variant'] == 0,
                        f'{name}: measured configuration differs from compiled configuration')
                require(row['cycles'] > 0 and row['retired'] > 1 and row['requests'] > 0, f'{name}: vacuous measurement')
                require(row['max_ftq'] <= ftq, f'{name}: impossible FTQ occupancy')
                require(prefetch != 0 or row['prefetch_requests'] == 0, f'{name}: disabled prefetch generated a request')
                # The SV fixture counts every checked retirement record and
                # stops at its one validated terminal trap. That final record
                # is not an architecturally retired instruction.
                row['architectural_instructions'] = row['retired'] - 1
                row['ipc'] = row['architectural_instructions'] / row['cycles']
                row['retirement_event_rate'] = row['retired'] / row['cycles']
                observed[key] = row
            elif line.startswith('CPU12_ARCH '):
                key, state = architecture(line.partition(' ')[2]);require(key not in arch, f'{name}: duplicate state {key}');arch[key] = state
            elif line.startswith('CPU12_ARCH_MEM '):
                key, state = memory(line.partition(' ')[2]);require(key not in mem, f'{name}: duplicate memory {key}');mem[key] = state
        require(set(observed) == expected and set(arch) == expected and set(mem) == expected,
                f'{name}: expected every workload/prediction/latency observation and full snapshot')
        for key in sorted(expected):
            profile, prediction, latency = key
            require(observed[key]['retired'] == int(arch[key]['order'], 16),
                    f'{name}: measurement retirement count differs from its checked architectural snapshot')
            full_key = f'workload={profile},ftq={ftq},prefetch={prefetch},prediction={prediction},latency={latency},seed={seed}'
            measurements[full_key] = observed[key]
            snapshot = {'state': arch[key], 'memory': mem[key]}
            comparison_key = profile, seed
            if comparison_key in snapshots:
                require(snapshots[comparison_key] == snapshot, f'architectural divergence: {full_key}')
            else:
                snapshots[comparison_key] = snapshot
    # The predictor-only campaign reports separately measured outcome
    # denominators. No CPI or frontend-stall inference is made from that trace.
    predictor = {}
    predictor_names = sorted(name for name in inventory if name.startswith('predictor-matrix-seed-'))
    require(len(predictor_names) == 2, 'two canonical predictor matrix runs required')
    for name in predictor_names:
        configured = inventory[name];tier = configured['tier'];args = configured.get('args', [])
        log = ROOT / f'build/cpu12/results/{name}.log'
        runs[name] = capture(log, tier, name, args, source_hashes)
        rows = []
        for line in log.read_text().splitlines():
            if line.startswith('CPU12_PREDICTOR_EXPERIMENT '):
                raw = fields(line.partition(' ')[2]);require('trace' in raw, 'missing predictor trace name')
                trace = raw.pop('trace')
                require(all(re.fullmatch(r'[0-9]+', value) for value in raw.values()), 'noninteger predictor measurement')
                row = {key: int(value) for key, value in raw.items()}
                require(set(row) == {'predictions', 'static_correct', 'fast_correct', 'backing_correct', 'checks', 'allocations', 'aging'}, 'incomplete predictor measurement')
                require(row['predictions'] == 256 and row['checks'] > 0, 'wrong predictor trace length or vacuous checks')
                require(0 <= row['static_correct'] <= row['predictions'], 'invalid static accuracy denominator')
                require(0 <= row.get('fast_correct', -1) <= row['predictions'] and
                        0 <= row.get('backing_correct', -1) <= row['predictions'], 'invalid predictor accuracy denominator')
                require(trace not in {item['trace'] for item in rows}, 'duplicate predictor trace')
                rows.append({'trace': trace, **row})
        require({r['trace'] for r in rows} == set(PREDICTOR_TRACES), f'{name}: exactly the eight immutable predictor trace patterns are required')
        predictor[name] = rows
    trace_sets = [{row['trace'] for row in rows} for rows in predictor.values()]
    require(all(keys == trace_sets[0] for keys in trace_sets), 'predictor trace configurations differ between canonical runs')
    cells = {}
    for profile, ftq, prefetch, prediction, latency in itertools.product(PROFILES, (2, 8), (0, 1), (0, 1), LATENCIES):
        key = f'workload={profile},ftq={ftq},prefetch={prefetch},prediction={prediction},latency={latency}'
        cells[key] = sum(key + f',seed={seed}' in measurements for seed in SEEDS)
        require(cells[key] == 2, f'missing paired-seed measurement {key}')
    for path in (SCRIPT, manifest_path, ROOT / 'tools/evidence.py', ROOT / 'cores/cpu12/verification/contract.md', ROOT / 'cores/cpu12/verification/interface.md'):
        source_hashes[relative(path)] = digest(path)
    return {'schema_version': 1, 'cpu': 12, 'status': 'pass', 'source_hashes': source_hashes,
            'defined': len(cells), 'hit': len(cells), 'unhit': [], 'cells': cells,
            'required_interactions': {name: sorted(cells) for name in INTERACTIONS},
            'architectural_equivalence': {'matched_groups': len(snapshots), 'configurations_per_group': 24,
                'compared': ['complete normalized exposed CSR state', 'all 32 integer and 32 FP registers', 'exact architectural byte map', 'terminal PC and retirement count'],
                'normalization': 'Only mcycle; every retirement is separately compared with the independent SV ISA model.'},
            'memory_timing': 'Every accepted external response receives exactly 0,7,31 modeled delay cycles; request stalls use the same seeded generator per workload.',
            'counter_conventions': {
                'retired': 'Checked retirement records, including the single validated terminal trap in each program.',
                'architectural_instructions': 'retired minus the single terminal trap; the SV fixture rejects every earlier trap.',
                'ipc': 'architectural_instructions divided by observed cycles; cycles include terminal-trap processing.',
                'retirement_event_rate': 'All checked retirement records divided by observed cycles; distinct from architectural IPC.'},
            'measurements': measurements, 'predictor_only': predictor, 'predictor_trace_catalog': PREDICTOR_TRACES, 'runs': runs,
            'limits': 'These are bounded RTL simulator measurements, not silicon frequency/area/power estimates. Predictor-only accuracy and full-core IPC are reported separately.',
            'reproduce': 'python3 cores/cpu12/verification/report-frontend-experiments.py'}


def main():
    parser = argparse.ArgumentParser();parser.add_argument('--output', type=Path, default=OUTPUT);args = parser.parse_args()
    try:
        record = recompute();args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(record, indent=2, sort_keys=True) + '\n')
        print(f"PASS CPU12 frontend experiments {record['hit']}/{record['defined']} matched cells; exact architectural equivalence; separate predictor observations")
        return 0
    except (EvidenceError, OSError, ValueError, KeyError, TypeError) as error:
        print(f'FAIL CPU12 frontend experiments: {error}', file=sys.stderr);return 1


if __name__ == '__main__':
    raise SystemExit(main())
