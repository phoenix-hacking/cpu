#!/usr/bin/env python3
"""Recompute the finite CPU14 graduation contract from archived executions.

This program performs evidence bookkeeping, not processor reference execution.
Every behavioral oracle remains in SystemVerilog. No compiler, solver, native
binary, downloaded dependency or historical build directory is needed here.
"""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import importlib.util
import itertools
import json
from pathlib import Path
import re
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[1]
BASE = ROOT / 'cores/cpu14/verification'
OUT = BASE / 'evidence/qualification'
CONTRACT = 'cores/cpu14/verification/qualification-contract.md'
SCHEMA = 1
SUITES = {
    'wave1': ('tools/cpu14-wave1.py', 18, 5),
    'wave2': ('tools/cpu14-wave2.py', 22, 11),
    'wave3': ('tools/cpu14-wave3.py', 26, 11),
    'backend-reset': ('tools/cpu14-backend-reset.py', 46, 8),
    'dtlb': ('tools/cpu14-dtlb.py', 8, 8),
    'search-isolation': ('tools/cpu14-search-isolation.py', 4, 1),
    'banked-cache': ('tools/cpu14-banked-cache.py', 12, 6),
    'bounded-memory': ('tools/cpu14-bounded-memory.py', 16, 2),
    'recovery-composition': ('tools/cpu14-recovery-composition.py', 2, 2),
}
METADATA = (
    'curriculum/cpus.json', 'verification/suite-index.json', 'README.md',
    'Makefile', 'tools/cpu14.mk', 'tools/check-curriculum.py',
    'tools/coverage-audit.py', 'cores/cpu14/README.md',
    'cores/cpu14/verification.md', 'cores/cpu14/wave-plan.md',
    'cores/cpu14/validation.md', '.github/workflows/cpu14.yml',
    'cores/cpu14/teaching-trace.md',
    '.github/workflows/cpu13.yml', '.github/workflows/verify.yml',
)
GATE_INPUTS = (
    'tools/finish-cpu14.py', 'tools/cpu14-archive.py',
    'tools/cpu14-formal-archive.py', 'tools/cpu14-inherited.py',
    'tools/cpu14-inherited-adapt.py', 'tools/cpu14-inherited-coverage.py',
    'tools/cpu14-inherited-width.py', 'tools/cpu14-inherited-width-prepare.py',
    'tools/cpu14-inherited-build-archive.py',
    'tools/cpu14-inherited-optimized.py',
    'tools/cpu14-inherited-frontend-matrix.py',
    'tools/cpu14-inherited-publish.py',
    'tools/cpu14-inherited-smp-controls.py',
    'tools/test-finish-cpu14.py', 'tools/test-cpu14-archive.py',
    'tools/test-cpu14-inherited.py', CONTRACT,
    'tools/test-cpu14-inherited-build-archive.py',
    'tools/test-cpu14-inherited-optimized.py',
    'tools/test-cpu14-inherited-frontend-matrix.py',
    'tools/test-cpu14-inherited-publish.py',
    'tools/test-cpu14-ci-handoff.py',
    'tools/test-cpu14-ci-parent-case.py',
    'cores/cpu14/verification/qualification-baseline.json',
    'cores/cpu14/verification/wave3-baseline.json',
    'cores/cpu14/verification/backend-reset-domains.md',
    'cores/cpu14/verification/memory-qualification-contract.md',
    'cores/cpu14/verification/inherited/sources.json',
    'cores/cpu14/verification/inherited/README.md',
    'cores/cpu14/verification/inherited/width/sources.json',
    'cores/cpu14/verification/formal/README.md',
    'cores/cpu14/verification/formal-issue/README.md',
    'cores/cpu14/verification/inherited/original-contract.json',
)


class EvidenceError(ValueError):
    pass


def require(condition, message):
    if not condition:
        raise EvidenceError(message)


def local(name):
    path = ROOT / name
    require(isinstance(name, str) and not Path(name).is_absolute() and
            path.resolve().is_relative_to(ROOT) and path.is_file(),
            'missing or escaping qualification input: ' + str(name))
    return path


def relative(path):
    return str(Path(path).relative_to(ROOT))


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def fingerprint(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True,
                         separators=(',', ':')).encode()).hexdigest()


def read(path):
    return json.loads(Path(path).read_text())


def write(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + '.tmp')
    temporary.write_text(value if isinstance(value, str) else
                         json.dumps(value, indent=2, sort_keys=True) + '\n')
    temporary.replace(path)


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, ROOT / path)
    result = importlib.util.module_from_spec(spec)
    sys.modules[name] = result
    spec.loader.exec_module(result)
    return result


def merge(target, incoming):
    for path, digest in incoming.items():
        require(path not in target or target[path] == digest,
                'evidence mixes source snapshots: ' + path)
        require(sha(local(path)) == digest, 'source changed: ' + path)
        target[path] = digest


def original_contract():
    baseline = read(BASE / 'wave3-baseline.json')
    preserved = read(BASE / 'qualification-baseline.json')
    require(sha(BASE / 'wave3-baseline.json') == preserved['stage_baseline_sha256'],
            'original stage baseline changed')
    wanted = ['CPU14-V%03d' % n for n in range(1, 15)] + ['CPU14-G001']
    require([r['id'] for r in baseline['requirements']] == wanted,
            'original fourteen scenarios and graduation obligation required')
    ledger = read(BASE / 'requirements.json')
    require([{k: r[k] for k in ('id', 'title', 'required_interactions')}
             for r in ledger['requirements']] == baseline['requirements'],
            'original requirement wording, order or interaction changed')
    plan = (BASE.parent / 'verification.md').read_text().split('## Environment', 1)
    require(len(plan) == 2 and hashlib.sha256(plan[1].encode()).hexdigest() ==
            baseline['normative_plan_sha256'], 'original normative verification plan changed')
    wave3 = read(BASE / 'wave3-sources.json')
    require(wave3['runs'] == preserved['wave3_runs'] and
            {k: {a: b for a, b in v.items() if a != 'sources'}
             for k, v in wave3['tiers'].items()} == preserved['wave3_tiers'] and
            [{k: v for k, v in p.items() if k != 'sources'} for p in wave3['lint']] ==
            preserved['wave3_lint'] and
            wave3['coverage_sources'] == preserved['wave3_coverage_sources'],
            'an original wave-three command, acceptance gate or lint profile changed')
    merge({}, preserved['preserved_inputs'])
    for name, expected in preserved['supplemental_manifests'].items():
        require(read(local(name)) == expected,
                'a supplemental configuration, seed, control or acceptance contract changed: ' + name)
    return baseline['requirements']


def native_campaign(name, driver, positive, negative, archive_validator):
    accepted = archive_validator.validate(driver, root=ROOT)
    require((accepted['positive_runs'], accepted['checker_negatives']) == (positive, negative),
            name + ': declared execution inventory changed')
    runner = archive_validator.load_runner(driver, ROOT)
    report = read(runner.EVIDENCE)
    require(sha(runner.EVIDENCE) == accepted['report_sha256'],
            name + ': report changed during validation')
    data = runner.read_manifest()
    prefix = relative(runner.BUILD) + '/'
    with zipfile.ZipFile(local(report['execution_archive']['path'])) as bundle:
        logs = {row['name']: bundle.read(row['log'][len(prefix):]).decode()
                for row in report['runs']}
    return {'accepted': accepted, 'report': report, 'manifest': data, 'logs': logs,
            'report_path': relative(runner.EVIDENCE)}


def tokens(line):
    pairs = [p.split('=', 1) for p in line.split()[1:]]
    require(all(len(p) == 2 for p in pairs) and len(dict(pairs)) == len(pairs),
            'malformed or duplicate witness fields')
    return dict(pairs)


def cohort(inventory, requirement_ids, suite, run, kind, points, witness=None):
    require(type(points) is int and points > 0, 'unobserved interaction cohort')
    key = '/'.join((suite, run['name'], kind))
    value = {'suite': suite, 'run': run['name'], 'kind': kind,
             'verified_points': points, 'log_sha256': run['log_sha256']}
    if witness is not None:
        value['witness_sha256'] = fingerprint(witness)
    for n in requirement_ids:
        requirement = 'CPU14-V%03d' % n
        require(key not in inventory[requirement], 'duplicate interaction cohort: ' + key)
        inventory[requirement][key] = value


def native_interactions(campaigns, inventory):
    closure_map = {'rename': (1,), 'schedule': (2, 9), 'collector': (3, 4, 8),
                   'bank': (3,), 'replica': (8,), 'completion': (7,), 'chain': (5,),
                   'prediction_recovery': (6, 12), 'reset': (14,), 'recycle': (14,)}
    for suite, campaign in campaigns.items():
        if suite in ('wave1', 'wave2'):
            continue
        for row in campaign['report']['runs']:
            if row['status'] != 'pass':
                continue
            observations = row['observations']
            text = campaign['logs'][row['name']]
            if suite == 'backend-reset':
                cells = {}
                for line in text.splitlines():
                    if line.startswith('CPU14_CLOSURE_CELL '):
                        values = tokens(line)
                        cells.setdefault(values['kind'], []).append(values)
                require(cells and set(cells) <= set(closure_map), 'missing backend interaction witnesses')
                for kind, values in cells.items():
                    cohort(inventory, closure_map[kind], suite, row, kind, len(values), values)
            elif suite == 'wave3':
                tier = row['tier']
                fields = {
                    'uvm': [('rename_cases', (1,)), ('schedule_cases', (2, 9))],
                    'operand': [('bank_points', (3,)), ('collector_points', (4, 8)), ('replica_points', (8,))],
                    'prediction': [('cases', (6,)), ('variable', (6,)), ('reuse', (6,))],
                    'completion': [('cases', (7,))],
                    'memory': [('resources', (10,)), ('split', (11,)), ('recovery', (12,)), ('resets', (14,))],
                    'reset': [('cells', (14,))],
                }.get(tier, [])
                if tier == 'core':
                    fields = [('tests', (13,))] if 'tests' in observations else [('cases', (14,))]
                require(fields, 'unmapped original positive tier: ' + tier)
                for field, ids in fields:
                    cohort(inventory, ids, suite, row, field, observations[field])
            elif suite in ('dtlb', 'search-isolation'):
                cohort(inventory, (10,), suite, row, 'resource', observations['cells'])
            elif suite == 'banked-cache':
                # Each order witness follows independently checked writes,
                # read values and post-store cache hits in the unchanged test.
                orders = [tokens(line) for line in text.splitlines()
                          if line.startswith('CPU14_CACHE_ORDER_CELL ')]
                require(len(orders) == 2, 'missing held-response store ordering witnesses')
                cohort(inventory, (10,), suite, row, 'cache_ports', observations['cells'])
                cohort(inventory, (11,), suite, row, 'store_order', len(orders), orders)
            elif suite == 'bounded-memory':
                for field, ids in [('resources', (10,)), ('protection', (10,)),
                                   ('split', (11,)), ('recovery', (12,)), ('resets', (14,))]:
                    cohort(inventory, ids, suite, row, field, observations[field])
            elif suite == 'recovery-composition':
                cohort(inventory, (12,), suite, row, 'same_edge_recovery', observations['cells'])
            else:
                raise EvidenceError('unmapped qualification campaign: ' + suite)


def measurements(wave3):
    """Extract accepted digital-model measurements; exclude terminal traps."""
    expected = set(itertools.product((1, 42), range(3), range(3), range(2), range(2)))
    seen, rows = set(), []
    for run in wave3['report']['runs']:
        if run['status'] != 'pass' or run['tier'] != 'core' or 'tests' not in run['observations']:
            continue
        for line in wave3['logs'][run['name']].splitlines():
            if not line.startswith('CPU14_W3_CORE_CASE '):
                continue
            fields = {key: int(value) for key, value in tokens(line).items()}
            key = tuple(fields[k] for k in ('seed', 'workload', 'mode', 'steering', 'stall'))
            require(key in expected and key not in seen and fields['width'] == 6 and
                    fields['events'] == 248 and fields['cycles'] > 0,
                    'missing, duplicate or invalid core measurement')
            seen.add(key)
            rows.append({**fields, 'retired_instructions': 247,
                         'ipc': round(247 / fields['cycles'], 9),
                         'run': run['name'], 'log_sha256': run['log_sha256']})
    require(seen == expected, 'the original 72 comparable core cases did not execute')
    rows.sort(key=lambda row: tuple(row[k] for k in ('seed', 'workload', 'mode', 'steering', 'stall')))
    groups = {}
    for row in rows:
        key = 'mode%d-policy%d' % (row['mode'], row['steering'])
        group = groups.setdefault(key, {'cases': 0, 'instructions': 0, 'cycles': 0,
                                       'prf_reads': 0, 'remote_launches': 0, 'bank_waits': 0})
        group['cases'] += 1
        group['instructions'] += row['retired_instructions']
        group['cycles'] += row['cycles']
        group['prf_reads'] += row['reads']
        group['remote_launches'] += row['remote']
        group['bank_waits'] += row['bank_waits']
    for group in groups.values():
        group['aggregate_ipc'] = round(group['instructions'] / group['cycles'], 9)
    return {'schema_version': SCHEMA, 'cpu': 14, 'status': 'pass',
            'scope': 'Declared digital model and programs; terminal trap excluded from IPC. No physical timing, area or power claim.',
            'cases': rows, 'groups': groups, 'defined': 72, 'hit': 72, 'unhit': []}


def teaching_trace(composition):
    """Select actual checked concurrent edges; never synthesize CPU events."""
    expected = set(itertools.product(range(2), repeat=3))
    selected = {}
    for run in composition['report']['runs']:
        if run['status'] != 'pass' or run['seed'] != 1:
            continue
        pending = None
        for line in composition['logs'][run['name']].splitlines():
            if line.startswith('CPU14_RECOVERY_EDGE '):
                require(pending is None, 'unpaired recovery teaching edge')
                pending = {key: int(value) for key, value in tokens(line).items()}
            elif line.startswith('CPU14_RECOVERY_CELL '):
                cell = {key: int(value) for key, value in tokens(line).items()}
                require(pending is not None, 'recovery cell has no actual observed edge')
                if (cell['profile'], cell['ports'], cell['delay'], cell['pressure']) == (2, 1, 1, 1):
                    key = (cell['branch_older'], cell['completed'], cell['probe'])
                    require(key in expected and key not in selected and cell['checks'] > 0 and
                            pending['commit_ready'] == 1 and pending['probe'] == cell['probe'],
                            'invalid or repeated recovery teaching cell')
                    selected[key] = {'seed': 1, 'run': run['name'], 'log_sha256': run['log_sha256'],
                                     'domain': cell, 'edge': pending}
                pending = None
        require(pending is None, 'uncompleted recovery teaching edge')
    require(set(selected) == expected, 'annotated trace lacks the complete selected age/completion/probe product')
    return {'schema_version': SCHEMA, 'cpu': 14, 'status': 'pass',
            'scope': 'Eight observed edges from the actual-backend recovery composition campaign; no invented waveform.',
            'defined': 8, 'hit': 8, 'unhit': [],
            'cases': [selected[key] for key in sorted(selected)]}


def teaching_markdown(trace):
    lines = [
        '# CPU14: reading an actual recovery edge', '',
        'This trace is extracted from the passing [recovery composition report](verification/evidence/recovery-composition/report.json) '
        'and its [raw execution archive](verification/evidence/recovery-composition/wave3-run.zip). '
        'The [machine-readable selection](verification/evidence/qualification/recovery-trace.json) binds each row to its run and log hash.', '',
        'The fixture connects the actual qualified backend, bounded memory path, DTLB, banked cache and coherent fabric. '
        'Its independent SystemVerilog age, byte and ownership ledgers check every selected edge and the final drain. '
        'Scalar and branch response services are explicit testbench boundary models; complete ISA programs are checked in the separate full-core campaigns.', '',
        '## Reading the table', '',
        'All rows use seed 1, clustered queue-balance placement, one-port quotas, remote latency 5, and occupied-queue pressure. '
        'Each row comes from a separate reset fixture. Cycle numbers are cumulative simulation edges, not a continuous instruction sequence across rows. '
        'The concurrent owners are the resolving store (S), returning load (L), newly accepted miss/merge request (M), and branch result (B). '
        'The completed older head has token 3, and commit-ready is asserted on every shown edge.', '',
        '| Branch is older than the first load | First load already completed | Coherent probe | Cycle | Concurrent owners | Recovery cutoff | Cutoff is killed |',
        '| --- | --- | --- | ---: | --- | ---: | --- |',
    ]
    for row in trace['cases']:
        cell, edge = row['domain'], row['edge']
        yes = lambda value: 'yes' if value else 'no'
        owners = 'S%d / L%d / M%d / B%d' % tuple(edge[k] for k in ('store', 'return', 'merge', 'branch'))
        lines.append('| %s | %s | %s | %d | %s | %d | %s |' % (
            yes(cell['branch_older']), yes(cell['completed']), yes(cell['probe']),
            edge['cycle'], owners, edge['cutoff'], yes(edge['inclusive'])))
    lines.extend([
        '', '## What the edge demonstrates', '',
        'When the first speculative load is older than the branch, resolving the store selects an inclusive load replay: '
        'the load itself and younger owners are killed. When the branch is older, its exclusive recovery wins; '
        'the branch can become durable while the younger loads and miss requests are removed. '
        'A completed load remains subject to the same memory-order correction.', '',
        'Commit-ready alone does not authorize retirement during redirect arbitration. The fixture checks that retirement is suppressed on this edge, '
        'the older head and store survive, all accepted transactions drain with their original identities, and exactly one authorized store eventually reaches memory. '
        'A coherent probe changes whether the concurrent request can merge with the previous miss generation; the checker requires the correct new miss or merge outcome.', '',
        'After drainage, the independent ledger checks survivor registers, killed destinations, physical-register conservation, the exact final store bytes, '
        'and the absence of pending routes or abandoned unit responses. The displayed row is emitted only after the edge population and priority checks; '
        'its paired cell marker is emitted after these final obligations pass.', '',
        '## Reproduce a failure and its repair', '',
        'The campaign includes two reversible observer mutations. One changes the observed recovery cutoff and must fail at '
        '`CPU14_RECOVERY_PRIORITY_ORACLE`; the other changes an observed killed architectural destination and must fail at '
        '`CPU14_RECOVERY_ARCH_ORACLE`. Removing the mutation restores the ordinary checked run. An unrelated crash earns no negative-test credit.', '',
        '```sh', 'make bootstrap14 CPU=14',
        'python3 tools/cpu14-recovery-composition.py wave3 --jobs 1 --publish',
        'python3 tools/cpu14-archive.py --driver tools/cpu14-recovery-composition.py', '```', '',
        'The [finite contract](verification/qualification-contract.md) distinguishes this actual-backend interaction evidence from complete architectural execution, '
        'bounded formal proofs and physical implementation measurements.', '',
    ])
    return '\n'.join(lines)


def validation_markdown(result, measured):
    totals = result['summary']
    lines = [
        '# CPU14 finite curriculum qualification', '',
        '**CPU14 has passed its declared finite stage contract.** All fourteen original CPU14-V001–V014 requirements and CPU14-G001 are checked. '
        'Their wording, interaction products and normative verification plan remain preserved. '
        'The [graduation certificate](verification/evidence/qualification/graduation.json) and '
        '[requirement ledger](verification/requirements.json) are recomputed from actual source-bound archives.', '',
        '## Delivered implementation', '',
        'The qualified six-wide core integrates deterministic ALU operand promises, banked and replicated register storage, retained collectors and durable completion, '
        'bounded LSQ searches, an exact-access checked DTLB, banked data-cache admission, age-qualified recovery, dispatch/IRQ quiesce, drained warm reset, '
        'and provider-coordinated transport-tag recycling. Four runtime profiles preserve architectural behavior across centralized, banked, clustered queue-balance '
        'and clustered source-locality delivery. The original wave-one and wave-two implementations remain available.', '',
        'The [implementation contract](verification/qualification-contract.md), [memory contract](verification/memory-qualification-contract.md), '
        '[backend domains](verification/backend-reset-domains.md) and [inherited adapter notes](verification/inherited/README.md) define the exact finite boundary. '
        'The downstream MMU and physical transport remain single-request services. A wider internal port quota does not imply multiple external memory transactions per cycle.', '',
        '## Executed campaigns', '',
        '| Campaign | Positive executions | Exact checker negatives |',
        '| --- | ---: | ---: |',
    ]
    for name, native in result['native'].items():
        label = name + (' (preserved historical gate)' if name in ('wave1', 'wave2') else '')
        lines.append('| %s | %d | %d |' % (label, native['positive_runs'], native['checker_negatives']))
    lines.extend([
        '| Inherited CPU13 contracts and adapter controls | %d | %d |' %
        (result['inherited']['positive'], result['inherited']['negative']),
        '| Separate inherited width supplement | %d | %d |' %
        (result['inherited_width']['positive'], result['inherited_width']['negative']), '',
        'The fresh stage total is **%s positive executions and %s exact checker negatives**. '
        'The preserved first two waves are shown separately and are not counted again in that total. '
        'Formal proof cases and adversarial tests of the evidence tools are also separate.' %
        (format(totals['positive_runs'], ','), format(totals['checker_negatives'], ',')), '',
        'Every one of the 751 original CPU13 outcome contracts is retained: changed full-core and backend paths execute in all four profiles, '
        'while unchanged isolated components execute once. This produces 2,419 canonical outcomes; eight explicit UVM operand-adapter controls '
        'and twenty-four SMP/SoC durable-owner, value and early-retirement controls are additional. '
        'The separate width supplement uses the original wide-straddle program images with external controls that expose the six-lane retirement boundary. '
        'Its sixteen outcomes do not replace canonical executions.', '',
        'The backend supplement covers all 32 execution-port masks and finite grant ages, prediction enabled and disabled, all legal rename products, '
        'partial collectors and physical-generation reuse, every nonempty subset of eight completion producers, selected-unit local/remote chains, '
        'actual promise/data-route recovery, occupied resets and real small-tag recycling. '
        'The memory supplement covers every vertex of the independent 1/2-search × 1/2-DTLB × 1/2-data-port cube, two seeds per vertex, '
        'exact protection failures, split-store byte-age forwarding, pressure, coherence and same-edge recovery.', '',
        '## Coverage, proof and checker acceptance', '',
        'Native CPU14 UVM closes **2,434/2,434 ordinary bins**. The unchanged inherited covergroups plus the explicitly separate width supplement close '
        '**144/144 ordinary bins in each of four profiles**. Positive illegal-bin hits are zero. Ignored bins remain separate. '
        'The compressed native databases retain every original counter, including zero counters, and must reconstruct the original raw database hash.', '',
        'Primary actual-RTL formal evidence contains **21 safety cases, 122 reached cover goals and three exact checker negatives**: '
        'the preserved 17/98/2 component campaign and the 4/24/1 actual-issue supplement. '
        'The latter retains states 0–31 and every protected assertion. Auxiliary cursor, invariant and encoding proofs are reported separately; '
        'they never inflate primary safety or cover totals. Resource exhaustion has no proof credit. '
        'See the [component scope](verification/formal/README.md) and [actual-issue scope](verification/formal-issue/README.md).', '',
        'The final gate checks current source bytes, exact configuration/seed and original-command inventories, compiler and execution identities, '
        'raw build and simulation logs, expected exits, exact negative-checker signatures, complete positive-only native coverage, and proof/trace identities. '
        'A passing JSON field alone cannot establish completion. Tests of the evidence boundary deliberately remove runs, duplicate profiles or port configurations, '
        'alter commands and sources, omit coverage, tamper with logs, and corrupt proof controls.', '',
        '## Measured digital-model behavior', '',
        'The [raw measurement table](verification/evidence/qualification/measurements.json) contains all 72 matched full-core cases: '
        'two seeds, three workload variants, three delivery modes, two steering settings and two pressure/latency profiles. '
        'Each case checks 248 retirement records: **247 retired instructions and one terminal trap**. IPC uses 247 as its numerator. '
        'The table below aggregates identical workload/seed/pressure populations; it is not a silicon frequency or benchmark claim.', '',
        '| Delivery mode / steering bit | Cases | Instructions | Cycles | Aggregate IPC | Actual PRF reads | Remote launches | Bank waits |',
        '| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |',
    ])
    for name, group in measured['groups'].items():
        lines.append('| %s | %d | %s | %s | %.6f | %s | %s | %s |' % (
            name, group['cases'], format(group['instructions'], ','), format(group['cycles'], ','),
            group['aggregate_ipc'], format(group['prf_reads'], ','),
            format(group['remote_launches'], ','), format(group['bank_waits'], ',')))
    lines.extend([
        '', 'Mode 0 is centralized, mode 1 is banked at one home, and mode 2 is clustered. The steering bit selects queue balance or first-source locality only in mode 2. '
        'The unrestricted pressure profile uses two read/write/remote ports and local/remote latency 1/2; the constrained profile uses one port and latency 2/4, '
        'with actual finite backpressure. Full rows retain workload, seed, timing profile and accepted-event counters so paired comparisons remain inspectable.', '',
        'Architectural traces, final CSR state and memory bytes must match before a measurement is accepted. Counter checks reconcile physical PRF reads, '
        'route launches/cancellations, replica writes and memory-stage handshakes with independent observations. '
        'The [annotated recovery trace](teaching-trace.md) explains actual concurrent events and provides a reproducible deliberate failure.', '',
        '## Reproduce and recheck', '',
        'A clean checkout can validate the published evidence without installing simulation or formal tools:', '',
        '```sh', 'make graduation CPU=14', '```', '',
        'To execute the complete fresh campaign with the pinned dependencies:', '',
        '```sh', 'make bootstrap14 CPU=14', 'make bootstrap14-formal CPU=14',
        'make qualification CPU=14 JOBS=1', '```', '',
        'The full run is substantial. The inherited runner resumes only executions whose exact source, binary, command, outcome and native coverage identities remain valid. '
        'Optimized host compilation uses O1 for hot simulator functions and O0 for slow initialization; every affected binary has a distinct checked recipe. '
        'Hardware timing, assertions, architectural checks, random seeds and coverage definitions are unchanged by host compiler optimization. '
        'CI partitions independent campaigns and reconstructs the aggregate from actual artifacts, then removes build products before the final archive-only gate.', '',
        '## Scope of completion', '',
        'This is completion of the declared finite curriculum stage. It does not establish arbitrary capacities or port counts, unbounded whole-core liveness, '
        'full ISA certification, physical timing/area/power, CDC/RDC sign-off, or correctness of an unspecified external coherent fabric. '
        'The original verification-closure field remains `not_claimed`; graduation has the explicit `declared_finite_stage_contract` scope. '
        'Provider reset/epoch promises and fair-service assumptions remain part of the contract.', '',
    ])
    return '\n'.join(lines)


def inherited_artifacts(summary, directory, canonical):
    expected = {directory / 'summary.json'}
    expected.update(directory / 'builds' / (name + '.build.json') for name in summary['builds'])
    expected.update(directory / 'build-logs' / (name + '-' + suffix + '.log')
                    for name in summary['builds'] for suffix in ('generate', 'link'))
    for row in summary['runs']:
        expected.update((directory / 'logs' / (row['name'] + '.log'),
                         directory / 'receipts' / (row['name'] + '.run.json')))
        if row['coverage']:
            expected.update(local(row['coverage'][field]) for field in ('template', 'counters'))
    if canonical:
        expected.add(directory / 'coverage-union.json')
    actual = {path for path in directory.rglob('*') if path.is_file()}
    require(actual == expected, 'inherited archived member inventory differs: ' + relative(directory))
    return {relative(path): sha(path) for path in sorted(expected)}


def inherited_contracts(data, original, width):
    """Require every original command in each independently required profile."""
    profiles = ('centralized', 'banked', 'clustered', 'steered')
    require(len(original['runs']) == 751 and set(data['tiers']) == set(original['tiers']),
            'original inherited tier inventory changed')
    expected_profiles = [{'id': i, 'name': name, 'mode': min(i, 2), 'steering': int(i == 3),
                          'read_ports': 2, 'core_write_ports': 2, 'core_predictive_enable': 1,
                          'backend_compat_write_ports': 1, 'backend_compat_predictive_enable': 0,
                          'remote_ports': 2, 'local_latency': 1, 'remote_latency': 2}
                         for i, name in enumerate(profiles)]
    require(data['profiles'] == expected_profiles, 'declared inherited profiles changed')
    affected = set()
    for name, old in original['tiers'].items():
        core = 'cores/cpu13/rtl/cpu13_core.sv' in old['sources']
        backend = 'cores/cpu13/rtl/cpu13_backend.sv' in old['sources']
        current = data['tiers'][name]
        instances = (2 if name in ('smp', 'soc') else 1) if core or backend else 0
        require(current['profile_instances'] == instances,
                'inherited instance count changed: ' + name)
        if core or backend:
            affected.add(name)
            required = ('cores/cpu14/rtl/cpu14_qualified_core.sv' if core else
                        'cores/cpu14/rtl/cpu14_qualified_backend.sv')
            require(required in current['sources'], 'inherited run bypasses the changed actual CPU14 path')
    expected = []
    for origin in original['runs']:
        for profile in range(4) if origin['tier'] in affected else (None,):
            name = origin['name'] + ('' if profile is None else '--' + profiles[profile])
            expected.append({**origin, 'origin_name': origin['name'], 'origin_contract': origin,
                             'profile': profile, 'name': name, 'campaign': 'canonical'})
    require(data['runs'] == expected, 'an inherited origin/profile/command was removed, duplicated or changed')
    controls = []
    for profile in range(4):
        for kind, fatal in (('external', 'CPU11_LIVE_VALUE'),
                            ('internal', 'CPU14_INHERITED_FUSION_INTERNAL_OWNER')):
            origin = {'tier': 'uvm', 'name': 'adapter-' + kind + '-negative',
                      'test': 'cpu14_inherited_' + kind + '_mutation_test',
                      'seed': 1, 'fatal_id': fatal, 'args': []}
            controls.append({**origin, 'name': origin['name'] + '--' + profiles[profile],
                             'profile': profile, 'campaign': 'adapter-negative',
                             'origin_contract': origin, 'origin_name': None})
    for tier in ('smp', 'soc'):
        for profile in range(4):
            for kind in ('durable-value', 'durable-owner', 'early-retire'):
                suffix = kind.upper().replace('-', '_')
                origin = {'tier': tier, 'name': f'adapter-{tier}-{kind}-negative',
                          'args': ['+SEED=1', '+MAX_DELAY=0', '+POLICY=0',
                                   '+FUSION_OFF', '+OPCACHE_OFF',
                                   '+CPU14_SMP_' + suffix + '_NEGATIVE'],
                          'feature_mode': {'fusion': 0, 'opcache': 0},
                          'standalone_fatal': 'CPU14_INHERITED_SMP_' + suffix}
                controls.append({**origin, 'name': origin['name'] + '--' + profiles[profile],
                                 'profile': profile, 'campaign': 'smp-adapter-negative',
                                 'origin_contract': origin, 'origin_name': None})
    require(data['adapter_controls'] == controls, 'one of the thirty-two exact adapter controls changed')
    expected_width = []
    for profile in range(4):
        for seed in (1, 42):
            origin = next(r for r in original['runs'] if r['name'] == f'wide_straddle-seed-{seed}-f1c1').copy()
            origin['exact'] = {**origin.get('exact', {}), 'completed_cases': 2, 'compared_events': 196}
            expected_width.append({**origin, 'name': f'width-seed-{seed}--' + profiles[profile],
                                   'profile': profile, 'origin_name': origin['name'],
                                   'origin_contract': origin, 'campaign': 'width-supplement'})
        for kind, test, fatal in (('architecture', 'cpu14_width_arch_mutation_test', 'CPU13_ARCH_VALUE'),
                                  ('operand', 'cpu14_width_operand_mutation_test', 'CPU11_LIVE_VALUE')):
            origin = {'tier': 'uvm', 'name': 'width-' + kind + '-negative',
                      'test': test, 'seed': 1, 'fatal_id': fatal, 'args': []}
            expected_width.append({**origin, 'name': origin['name'] + '--' + profiles[profile],
                                   'profile': profile, 'origin_name': None,
                                   'origin_contract': origin, 'campaign': 'width-negative'})
    require(width['runs'] == expected_width and width['adapter_controls'] == [],
            'a separate width original-image/profile/control contract changed')


def formal_campaigns():
    validator = module('cpu14_finish_formal', 'tools/cpu14-formal-archive.py')
    original = validator.validate_original(ROOT)
    require(tuple(original[k] for k in ('safety_cases', 'reached_covers', 'checker_negative_count')) ==
            (17, 98, 2), 'original formal case or cover inventory changed')
    issue = validator.validate_issue(ROOT)
    expected = {'safety_cases': 4, 'reached_covers': 24, 'checker_negative_count': 1,
                'auxiliary_cursor_proofs': 5, 'auxiliary_cursor_controls': 5,
                'auxiliary_invariant_lemmas': 5, 'auxiliary_invariant_controls': 5,
                'invariant_nonvacuity_checks': 15,
                'auxiliary_encoding_equivalences': 5, 'auxiliary_encoding_controls': 5,
                'encoding_nonvacuity_checks': 5, 'lifted_cover_goals': 24,
                'lifted_checker_controls': 1, 'preflight_scenarios': 7,
                'preflight_artifacts': 28}
    require(all(issue.get(key) == value for key, value in expected.items()),
            'actual-issue primary or auxiliary proof inventory incomplete')
    require(type(issue.get('original_trace_lifts')) is int and
            5 <= issue['original_trace_lifts'] <= 25,
            'missing original-model satisfiability checks for accepted formal traces')
    sources, artifacts = {}, {}
    for folder in ('formal', 'formal-issue'):
        path = BASE / folder / 'evidence.json'
        report = read(path)
        merge(sources, report['source_hashes'])
        archive = local(report['execution_archive']['path'])
        require(sha(archive) == report['execution_archive']['sha256'], 'formal archive changed')
        artifacts.update({relative(path): sha(path), relative(archive): sha(archive)})
    return {'original': original, 'issue': issue,
            'primary_totals': {'safety_cases': 21, 'reached_covers': 122, 'checker_negatives': 3}}, sources, artifacts


def collect():
    requirements = original_contract()
    archive = module('cpu14_finish_native', 'tools/cpu14-archive.py')
    campaigns, sources, artifacts = {}, {}, {}
    for name, (driver, positive, negative) in SUITES.items():
        print('VALIDATE CPU14 ' + name, flush=True)
        current = native_campaign(name, driver, positive, negative, archive)
        campaigns[name] = current
        merge(sources, current['accepted']['source_hashes'])
        artifacts[current['report_path']] = current['accepted']['report_sha256']
        artifacts[current['report']['execution_archive']['path']] = current['accepted']['archive_sha256']
    ordinary = campaigns['wave3']['accepted']['functional_coverage']['ordinary']
    illegal = campaigns['wave3']['accepted']['functional_coverage']['illegal']
    require(ordinary['defined'] == 2434 and ordinary['hit'] == 2434 and
            not ordinary['unhit'] and illegal['defined'] == 19 and illegal['hit'] == 0,
            'original native UVM coverage inventory is incomplete')
    inventory = {row['id']: {} for row in requirements}
    native_interactions(campaigns, inventory)
    print('VALIDATE CPU14 inherited canonical and width archives', flush=True)
    inherited = module('cpu14_finish_inherited', 'tools/cpu14-inherited.py')
    inherited_contracts(read(BASE / 'inherited/sources.json'),
                        read(ROOT / 'cores/cpu14/verification/inherited/original-contract.json'),
                        read(BASE / 'inherited/width/sources.json'))
    canonical = inherited.validate_archive()
    width_validator = module('cpu14_finish_width', 'tools/cpu14-inherited-width.py')
    width = width_validator.validate_archive()
    union = width_validator.validate_union(canonical, width)
    compiler_archive = module('cpu14_finish_inherited_compiler', 'tools/cpu14-inherited-build-archive.py')
    for accepted in compiler_archive.validate(root=ROOT):
        merge(sources, accepted['source_hashes'])
        artifacts.update(accepted['artifacts'])
    require(canonical['status'] == width['status'] == 'recorded_passing_campaign' and
            tuple(canonical['summary'][k] for k in ('executions', 'positive', 'negative', 'canonical_origin_outcomes')) ==
            (2451, 2290, 161, 751) and
            tuple(width['summary'][k] for k in ('executions', 'positive', 'negative')) == (16, 8, 8),
            'the preserved inherited execution inventory is incomplete')
    for name, summary, directory in (
            ('inherited', canonical, BASE / 'inherited/evidence'),
            ('inherited-width', width, BASE / 'inherited/width/evidence')):
        for build in summary['builds'].values():
            merge(sources, build['inputs']['source_hashes'])
        artifacts.update(inherited_artifacts(summary, directory, name == 'inherited'))
        for row in summary['runs']:
            merge(sources, row['runner_hashes'])
            if row['result'] == 'pass':
                cohort(inventory, (13,), name, row, 'original_oracle', 1)
    print('VALIDATE CPU14 original and actual-issue formal archives', flush=True)
    formal, bound_formal, formal_artifacts = formal_campaigns()
    merge(sources, bound_formal)
    artifacts.update(formal_artifacts)
    merge(sources, {name: sha(local(name)) for name in GATE_INPUTS})
    measured = measurements(campaigns['wave3'])
    measured['source_hashes'] = dict(sorted(sources.items()))
    trace = teaching_trace(campaigns['recovery-composition'])
    trace['source_hashes'] = dict(sorted(sources.items()))
    native_totals = {
        'positive_runs': sum(c['accepted']['positive_runs'] for n, c in campaigns.items() if n not in ('wave1', 'wave2')),
        'checker_negatives': sum(c['accepted']['checker_negatives'] for n, c in campaigns.items() if n not in ('wave1', 'wave2')),
    }
    totals = {'positive_runs': native_totals['positive_runs'] + 2290 + 8,
              'checker_negatives': native_totals['checker_negatives'] + 161 + 8,
              'canonical_origin_contracts': 751, 'requirements': 15,
              'native_uvm_ordinary_bins': 2434, 'inherited_ordinary_bins_per_profile': 144,
              'inherited_profiles': 4, 'positive_illegal_bins': 0,
              'primary_safety_cases': 21, 'primary_reached_covers': 122,
              'primary_formal_checker_negatives': 3, 'measurement_cases': 72, 'annotated_trace_cases': 8}
    gates = {**{'native/' + name: c['accepted']['positive_runs'] + c['accepted']['checker_negatives']
                for name, c in campaigns.items()},
             'inherited/original_contracts': 751, 'inherited/executions': 2451,
             'inherited/width_executions': 16, 'coverage/native_ordinary': 2434,
             'coverage/inherited_ordinary': 4 * 144, 'formal/primary_safety': 21,
             'formal/primary_covers': 122, 'formal/primary_controls': 3,
             'formal/cursor_proofs': 5, 'formal/cursor_controls': 5,
             'formal/invariant_lemmas': 5, 'formal/invariant_controls': 5,
             'formal/invariant_nonvacuity': 15, 'formal/tool_preflights': 7,
             'formal/encoding_equivalences': 5, 'formal/encoding_controls': 5,
             'formal/encoding_nonvacuity': 5,
             'formal/original_trace_lifts': formal['issue']['original_trace_lifts'],
             'formal/lifted_cover_goals': 24, 'formal/lifted_checker_controls': 1,
             'measurements/core_cases': 72, 'teaching/observed_recovery_edges': 8}
    certificates = {}
    for requirement in requirements:
        identifier = requirement['id']
        cells = (gates if identifier == 'CPU14-G001' else
                 {key: value['verified_points'] for key, value in inventory[identifier].items()})
        require(cells and all(type(n) is int and n > 0 for n in cells.values()),
                identifier + ': missing observed interaction product')
        certificates[identifier] = {
            'schema_version': SCHEMA, 'cpu': 14, 'status': 'pass',
            'requirement_id': identifier, 'contract': CONTRACT,
            'source_hashes': dict(sorted(sources.items())),
            'scope': 'Complete declared finite cohorts; each point is earned by its archived independent oracle.',
            'defined': len(cells), 'hit': len(cells), 'unhit': [],
            'verified_points': sum(cells.values()), 'cells': dict(sorted(cells.items())),
            'inventory': dict(sorted(inventory[identifier].items())),
        }
    result = {'schema_version': SCHEMA, 'cpu': 14, 'status': 'pass',
              'graduation_status': 'checked', 'graduation_scope': 'declared_finite_stage_contract',
              'verification_closure': 'not_claimed', 'contract': CONTRACT,
              'source_hashes': dict(sorted(sources.items())),
              'artifact_hashes': dict(sorted(artifacts.items())), 'summary': totals,
              'native': {name: c['accepted'] for name, c in campaigns.items()},
              'inherited': canonical['summary'], 'inherited_width': width['summary'],
              'inherited_coverage': {p: {k: {a: b for a, b in v.items() if a != 'counts'}
                                           for k, v in kinds.items()}
                                     for p, kinds in union['profiles'].items()},
              'formal': formal, 'defined': len(gates), 'hit': len(gates), 'unhit': [],
              'cells': gates,
              'requirement_certificates': {key: fingerprint(value) for key, value in certificates.items()},
              'measurements_sha256': fingerprint(measured), 'teaching_trace_sha256': fingerprint(trace)}
    # Detect asynchronous source or artifact edits during a long archive audit.
    merge({}, sources)
    merge({}, artifacts)
    return result, certificates, measured, trace


def closed_ledger(certificates):
    rows = []
    for old in original_contract():
        path = relative(OUT / (old['id'] + '.json'))
        cells = sorted(certificates[old['id']]['cells'])
        rows.append({**old, 'status': 'checked', 'open': [], 'inapplicability_reason': None,
                     'evidence': [{'kind': 'coverage', 'path': path,
                                   'detail': 'Archive-validated complete finite interaction cohorts; source and artifact identities are recomputed by finish-cpu14.py.'}],
                     'interaction_evidence': [{'interaction': interaction, 'path': path,
                                               'required_cells': cells, 'hit_cells': cells}
                                              for interaction in old['required_interactions']]})
    return {'schema_version': SCHEMA, 'cpu': 14, 'requirements': rows}


def publish_metadata(result):
    """Update only CPU14 completion metadata after all executable gates pass."""
    require(result['status'] == 'pass' and result['summary']['requirements'] == 15,
            'cannot publish unqualified stage metadata')
    shared = {'graduation_status': 'checked', 'graduation_scope': 'declared_finite_stage_contract',
              'verification_closure': 'not_claimed', 'implementation_contract': CONTRACT,
              'completed_waves': [1, 2, 3], 'implementation_waves': 3,
              'graduation_requirements': 'cores/cpu14/verification/requirements.json',
              'validation_report': 'cores/cpu14/validation.md',
              'uvm_execution_status': 'recorded_passing_campaign'}
    course = read(ROOT / 'curriculum/cpus.json')
    cpu = next(row for row in course['cpus'] if row['id'] == 'cpu14')
    cpu.update(shared)
    cpu.update({key: 'implemented' for key in ('rtl_status', 'executable_suite_status',
                'standalone_suite_status', 'unit_suite_status', 'uvm_suite_status')})
    cpu.update(implementation_scope='qualified_finite_curriculum_contract',
               rtl_top='cpu14_qualified_core', simulation_top='cpu14_qualification_core_tb',
               uvm_simulation_top='cpu14_qualification_uvm_top',
               uvm_top_source='cores/cpu14/verification/uvm/cpu14_qualification_uvm_top.sv',
               execution_evidence=relative(OUT / 'graduation.json'))
    suite_index = read(ROOT / 'verification/suite-index.json')
    suite = next(row for row in suite_index['suites'] if row['cpu'] == 'cpu14')
    suite.update(shared)
    suite.update(execution_status='recorded_passing_campaign', evidence=relative(OUT / 'graduation.json'),
                 executable_mapping='cores/cpu14/verification/qualification-baseline.json')
    for row in (cpu, suite):
        row.pop('active_wave', None)
        row.pop('qualification_progress', None)
    write(ROOT / 'curriculum/cpus.json', course)
    write(ROOT / 'verification/suite-index.json', suite_index)
    total = result['summary']
    announcement = (
        '**CPU14 has completed its declared finite curriculum qualification.** The six-wide qualified core integrates '
        'deterministic operand promises, banked/clustered delivery, bounded LSQ search, checked DTLB and data-cache ports, '
        'composed recovery, drained reset and transport-epoch recycling. Its [validation record](cores/cpu14/validation.md) '
        f"binds {total['positive_runs']:,} fresh positive executions, {total['checker_negatives']} exact checker negatives, "
        'complete native and inherited functional bins, bounded actual-RTL proofs and all fifteen original graduation obligations. '
        'The [annotated recovery trace](cores/cpu14/teaching-trace.md) explains actual accepted events. '
        'Earlier engineering waves remain reproducible; the qualification scope is finite and explicit.')
    readme = (ROOT / 'README.md').read_text()
    readme, count = re.subn(r'^\*\*CPU14\b[^\n]*', announcement, readme, flags=re.M)
    require(count == 1, 'root README lacks its single CPU14 status paragraph')
    row = ('| [CPU14](cores/cpu14/validation.md) | %s fresh positives and %s exact negatives; 751 inherited original contracts retained | '
           '2,434 native ordinary bins and 144 per inherited profile; 21 bounded safety cases, 122 covers and 15 checked requirements |' %
           (format(total['positive_runs'], ','), total['checker_negatives']))
    if re.search(r'^\| \[CPU14\]', readme, re.M):
        readme = re.sub(r'^\| \[CPU14\][^\n]*', row, readme, flags=re.M)
    else:
        readme, count = re.subn(r'(^\| \[CPU13\][^\n]*)', lambda m: m.group(1) + '\n' + row, readme, flags=re.M)
        require(count == 1, 'root README lacks its CPU13/CPU14 evidence table boundary')
    readme = readme.replace("# Execute CPU14's finite third-wave qualification; full graduation remains open.",
                            '# Execute and independently recheck the complete finite CPU14 contract.')
    readme = readme.replace('make wave3 CPU=14 JOBS=1', 'make qualification CPU=14 JOBS=1\nmake graduation CPU=14')
    readme = re.sub(r'^\| `cores/cpuNN/verification/sources\.json`[^\n]*',
                    '| `cores/cpuNN/verification/sources.json` | Ordered executable contracts; CPU14 preserves separate wave and supplement manifests plus its complete inherited mapping |',
                    readme, flags=re.M)
    write(ROOT / 'README.md', readme)
    lesson = (BASE.parent / 'README.md').read_text()
    marker = '## Wave-two implementation'
    if marker not in lesson:
        marker = '## Preserved wave-two implementation'
    require(lesson.count(marker) == 1, 'CPU14 historical lesson boundary changed')
    historical = lesson.split(marker, 1)[1]
    historical_intro = ('The following section records the earlier wave-two boundary. '
                        'The qualified implementation and final gate above include its later-stage obligations.')
    historical = historical.lstrip('\n')
    if historical.startswith(historical_intro + '\n'):
        historical = historical[len(historical_intro):].lstrip('\n')
    historical = historical.replace('The broader speculative wakeup obligation in CPU14-V006 remains open.',
                                    'The qualified wave-three implementation adds and verifies deterministic ALU readiness promises separately.')
    historical = historical.replace('Those complete reset/quiesce obligations remain part of CPU14-V014 and wave three.',
                                    'The qualified wave-three reset and recycling campaigns address those additional CPU14-V014 obligations.')
    historical = historical.replace('records these partial contributions with every original requirement still open.',
                                    'now records complete finite-stage qualification; this historical report retains the earlier contribution.')
    historical = re.sub(r'## Remaining qualification\n.*?(?=## Width becomes a communication problem)',
                        '## Scope after graduation\n\nThe [finite qualification contract](verification/qualification-contract.md) records all supported configurations, '
                        'complete observed interaction products and remaining physical/unbounded-proof limits. '
                        'The lesson below retains the original CPU14 design objectives.\n\n', historical, flags=re.S)
    prefix = '''# CPU14 — Six-wide scalable backend

**Status: the declared finite curriculum contract is complete.** All fourteen original scenarios and the graduation obligation are checked against current source-bound execution evidence. Prerequisite: [CPU13](../cpu13/README.md). Next: [CPU15](../cpu15/README.md).

The [validation record](validation.md), [implementation contract](verification/qualification-contract.md), [requirement ledger](verification/requirements.json), and [annotated recovery trace](teaching-trace.md) describe the delivered result and its exact limits. The three engineering waves remain reproducible; their earlier evidence is preserved separately.

## Qualified implementation

`cpu14_qualified_core` integrates the six-lane backend with deterministic ALU operand promises, banked replicated PRFs, retained collectors, staged durable completion, bounded memory service and a guarded reset boundary. Actual data must validate a readiness promise before a consumer can use it. Busy clearing, replica writes and ROB completion still require accepted durable writeback.

`cpu14_lsq_bounded`, `cpu14_dtlb`, `cpu14_memory_pipeline_bounded` and the published `cpu14_banked_dcache` are connected to the qualified core. Independent one/two-port LSQ-search, DTLB and data-cache combinations preserve the byte-age, identity, permission and recovery contracts. The DTLB retains successful checks for exact access extent and protection context. The lower MMU and physical transport remain single-request services.

Quiesce blocks ordinary and IRQ admission and drains accepted obligations. Warm reset requires local drain and an external coherent-idle barrier. Transport tags survive local reset; a provider acknowledgment authorizes an epoch change only after old responses are impossible. The actual-core tests exercise occupied structures, stale responses and small-tag recycling.

Native and inherited Accellera UVM campaigns use independent architectural, producer-lifetime and accepted-event checks. Every original CPU13 outcome remains mapped; changes to observation interfaces have separate deliberate-error controls. Reduced actual-RTL proofs and their assumptions are recorded independently from simulation and coverage.

## Reproduce qualification

```sh
# Revalidate all published archives without installed simulation tools.
make graduation CPU=14

# Execute the complete fresh finite campaign with pinned tools.
make bootstrap14 CPU=14
make bootstrap14-formal CPU=14
make qualification CPU=14 JOBS=1
```

Use `make test CPU=14` for the original complete-core cases, `make uvm CPU=14` for the native backend UVM matrix, `make supplements CPU=14` for the expanded interaction products, and `make inherited CPU=14` for the complete inherited and width campaigns. `make formal CPU=14` runs the preserved component proofs and actual-issue supplement. The full campaign is substantial; inherited resume accepts only current checked evidence.

## Preserved wave-two implementation

The following section records the earlier wave-two boundary. The qualified implementation and final gate above include its later-stage obligations.
'''
    write(BASE.parent / 'README.md', prefix + '\n' + historical)
    plan = (BASE.parent / 'verification.md').read_text().split('## Environment', 1)
    require(len(plan) == 2, 'normative verification plan boundary missing')
    preface = '''# CPU14 verification plan

**Status: all fourteen original CPU14 scenarios and CPU14-G001 are checked for the declared finite stage contract.** [Lesson](README.md). Inherit [CPU13](../cpu13/verification.md), retaining centralized, banked and clustered architectural comparisons.

The [qualification contract](verification/qualification-contract.md), [validation record](validation.md), [final certificate](verification/evidence/qualification/graduation.json) and [requirement ledger](verification/requirements.json) bind the completed implementation to actual executions, raw coverage, exact checker controls, bounded proofs and observed teaching traces. Native and inherited campaigns, the separate width supplement, preserved historical waves and auxiliary proof lemmas retain distinct scopes and counts.

The qualified core includes bounded LSQ search, checked exact-access DTLB ports, banked data-cache admission, actual-backend same-edge recovery, occupied reset/quiesce and provider-coordinated epoch recycling. Original wave-one/two RTL and evidence remain available. Completion is finite curriculum qualification; unbounded whole-core proof and physical implementation are outside this contract.

Every original environment paragraph, scenario row, interaction product and graduation statement below remains byte-for-byte normative. The final gate checks the preserved baseline before accepting any completion state.

## Environment'''
    write(BASE.parent / 'verification.md', preface + plan[1])
    # The original wave-one source snapshot includes wave-plan.md. Preserve
    # that historical document exactly; current status belongs in the final
    # validation record and stage metadata, not the source-bound old plan.


def metadata():
    cpu = next(row for row in read(ROOT / 'curriculum/cpus.json')['cpus'] if row['id'] == 'cpu14')
    suite = next(row for row in read(ROOT / 'verification/suite-index.json')['suites'] if row['cpu'] == 'cpu14')
    common = {'graduation_status': 'checked', 'graduation_scope': 'declared_finite_stage_contract',
              'verification_closure': 'not_claimed', 'implementation_contract': CONTRACT,
              'completed_waves': [1, 2, 3], 'implementation_waves': 3,
              'graduation_requirements': 'cores/cpu14/verification/requirements.json'}
    require(all(cpu.get(k) == v and suite.get(k) == v for k, v in common.items()),
            'curriculum and suite metadata do not describe the completed finite contract')
    require(all(cpu.get(k) == 'implemented' for k in ('rtl_status', 'executable_suite_status',
            'standalone_suite_status', 'unit_suite_status', 'uvm_suite_status')) and
            cpu.get('implementation_scope') == 'qualified_finite_curriculum_contract' and
            cpu.get('rtl_top') == 'cpu14_qualified_core' and
            cpu.get('simulation_top') == 'cpu14_qualification_core_tb' and
            cpu.get('uvm_simulation_top') == 'cpu14_qualification_uvm_top' and
            cpu.get('uvm_top_source') == 'cores/cpu14/verification/uvm/cpu14_qualification_uvm_top.sv' and
            cpu.get('uvm_execution_status') == suite.get('uvm_execution_status') == 'recorded_passing_campaign' and
            suite.get('execution_status') == 'recorded_passing_campaign' and
            cpu.get('execution_evidence') == suite.get('evidence') == relative(OUT / 'graduation.json'),
            'inconsistent final implementation or execution metadata')
    files = (*METADATA, relative(BASE / 'requirements.json'))
    return {'schema_version': SCHEMA, 'cpu': 14, 'status': 'pass',
            'graduation_sha256': sha(OUT / 'graduation.json'),
            'metadata_hashes': {name: sha(local(name)) for name in files}}


def check(write_evidence=False, bind=False):
    result, certificates, measured, trace = collect()
    ledger = closed_ledger(certificates)
    outputs = {OUT / 'graduation.json': result, OUT / 'measurements.json': measured,
               OUT / 'recovery-trace.json': trace,
               BASE.parent / 'teaching-trace.md': teaching_markdown(trace),
               BASE.parent / 'validation.md': validation_markdown(result, measured),
               BASE / 'requirements.json': ledger,
               **{OUT / (identifier + '.json'): value for identifier, value in certificates.items()}}
    if write_evidence:
        # All substantive gates already passed before any completion state is
        # written. A partial or failed campaign cannot close even one row.
        for path, value in outputs.items():
            write(path, value)
        publish_metadata(result)
    else:
        for path, value in outputs.items():
            observed = path.read_text() if isinstance(value, str) else read(path)
            require(observed == value, 'published completion differs from executed evidence: ' + relative(path))
    if bind:
        write(OUT / 'metadata.json', metadata())
    elif not write_evidence:
        require(read(OUT / 'metadata.json') == metadata(), 'final metadata binding changed')
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--write', action='store_true', help='publish certificates and close the ledger only after every gate passes')
    parser.add_argument('--bind', action='store_true', help='bind the final curriculum, documentation and CI metadata')
    args = parser.parse_args()
    try:
        result = check(args.write, args.bind)
        print('CPU14_GRADUATION_PASS ' + json.dumps(result['summary'], sort_keys=True))
        return 0
    except (ValueError, RuntimeError, OSError, KeyError, TypeError, zipfile.BadZipFile) as error:
        print('FAIL CPU14 graduation: ' + str(error), file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
