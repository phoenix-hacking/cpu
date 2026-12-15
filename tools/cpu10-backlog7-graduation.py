#!/usr/bin/env python3
"""Compose original CPU10 graduation from independently validated archives.

The preparation action rechecks already executed simulations and documents the
remaining prerequisites. Only complete actual-source formal and external OS
qualification can produce a G007 proposal. No action starts a simulator or
solver, and no earlier requirement or acceptance rule is edited here.
"""
from __future__ import annotations

import argparse
import copy
import gzip
import hashlib
import importlib.util
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT / 'tools') not in sys.path:
    sys.path.insert(0, str(ROOT / 'tools'))
SELF = Path(__file__).resolve()
OUT = ROOT / 'cores/cpu10/verification/backlog7/graduation'
LEDGER = ROOT / 'cores/cpu10/verification/requirements.json'
PRIOR = ROOT / 'cores/cpu10/verification/backlog4/coverage.json'
BASE = '50823858c35dd3f10151d935ee955a07d4f22c93'
IDENTITY = 'CPU10-G007'
LESSON = OUT / 'original-lesson.md.gz'
LESSON_SHA256 = 'f31b02b16b7875d6254fe2714f165fd48d12d13ff0cbaf38cf7ec045f759fdb2'
BOOT_SCOPE = (
    'One cold boot of unchanged production RTL through OpenSBI 1.6 and Linux 6.12.60 to checked userspace. '
    'The exact clock-only simulator resumes an unbroken checkpoint chain; no CPU model or warm guest is '
    'substituted. SMP guests pin processes to both harts, independently check getcpu, and verify the shared atomic '
    'sum of 1024. Per-hart S/U retirement, Sv39, traps, normal simulator exit and a named malformed-DTB input '
    'negative are required. This is external integration evidence, separate from protocol/order coverage, formal '
    'proof, graduation and physical signoff.')
SCOPE = (
    'All twenty other original CPU10 requirements are prerequisites; the eighteen earlier checked rows, '
    'all twenty-one IDs/titles/interaction texts and every original G007 sentence remain unchanged. '
    'Complete source-bound inherited/native/ISA/SMP archives, 56 canonical runs, all 57 ordinary native bins, '
    'all twelve finite scenario products, 33/33 and 36/36 physical-register pressure, both namespaces of '
    'the exact snapshot-leak lineage, protected old sources, reserved x0, writable f0, disabled aliases, '
    'replay-based recovery, both required observer negatives, an actual RTL failure/repair and five '
    'equal-architecture controlled measurements are revalidated. Complete reduced actual-source formal '
    'safety/nonvacuity/fair-progress qualification and an annotated reset-reachable witness, plus actual '
    'two-hart OpenSBI/Linux/userspace execution, remain required. This is archived curriculum graduation, '
    'not a new simulation/proof run, unrestricted geometry/ISA proof, human oral-exam grade or physical signoff.')


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, ROOT / path)
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


old = module('cpu10_graduation_prior', 'tools/cpu07-10-backlog4-closures.py')
audit = module('cpu10_graduation_audit', 'tools/coverage-audit.py')


def read(path):
    return json.loads(Path(path).read_text())


def write(path, value):
    Path(path).write_text(json.dumps(value, sort_keys=True, indent=2) + '\n')


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def rel(path):
    return str(Path(path).relative_to(ROOT))


def fingerprint(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def original_row(identity):
    return next(row for row in old.baseline(10)['requirements'] if row['id'] == identity)


def prior_archive():
    previous = old.derive(10)
    if previous != read(PRIOR):
        raise ValueError('Original complete CPU10 finite/native archives changed')
    return previous


def tiny_prfs():
    """Parse actual archived summaries after the original validator accepted them."""
    record = read(ROOT / 'cores/cpu10/verification/backlog/results.json')
    observed = {}
    for run in record['rows']:
        if run['expected_fatal'] is not None:
            continue
        expected_name = re.fullmatch(r'unit(-small)?-seed-(1|42|257)', run['name'])
        if not expected_name or run['exit_code'] != 0:
            raise ValueError('Wrong tiny-PRF positive execution inventory')
        lines = re.findall(r'^CPU10_BACKEND_PASS (.+)$', (ROOT / run['log']).read_text(), re.M)
        if len(lines) != 1:
            raise ValueError('Missing unique actual tiny-PRF summary')
        fields = dict(re.findall(r'(\w+)=(\d+)', lines[0]))
        if ' '.join(f'{key}={value}' for key, value in fields.items()) != lines[0]:
            raise ValueError('Malformed or duplicate tiny-PRF summary fields')
        fields = {key: int(value) for key, value in fields.items()}
        size = 33 if expected_name[1] else 36
        if ((fields['entries'], fields['integer_regs'], fields['fp_regs'], fields['seed'])
                != (8, size, size, int(expected_name[2]))
                or fields['scenarios'] != 4095 or fields['snapshot_reuse'] != 2):
            raise ValueError('Tiny-PRF configuration or exact leak lineage changed')
        for name in ('integer_exhaustion', 'fp_exhaustion', 'old_sources', 'late_reuse',
                     'nested_recoveries', 'full_queue', 'checks', 'allocations', 'retired'):
            if fields[name] <= 0:
                raise ValueError('Tiny-PRF lifetime/pressure antecedent was not reached: ' + name)
        observed[run['name']] = {'log': run['log'], 'log_sha256': sha(ROOT / run['log']),
                                 'metrics': fields}
    if set(observed) != {f'{tier}-seed-{seed}' for tier in ('unit', 'unit-small') for seed in (1, 42, 257)}:
        raise ValueError('A declared tiny-PRF geometry or seed is missing')
    return observed


def experiments():
    values = read(ROOT / 'cores/cpu10/verification/backlog4/core/results.json')['runs'][1]['observed']['experiments']
    if len(values) != 10:
        raise ValueError('Missing controlled equal-architecture experiment')
    for index, (normal, serial) in enumerate(zip(values[::2], values[1::2])):
        if ((normal['workload'], normal['baseline'], serial['workload'], serial['baseline']) != (index, 0, index, 1)
                or normal['events'] != serial['events'] or normal['trace'] != normal['events']
                or serial['trace'] != serial['events'] or serial['occupancy'] != 1
                or normal['cycles'] >= serial['cycles']):
            raise ValueError('Changed controlled same-work comparison')
    if values[2]['physical_empty'] <= 0 or values[2]['stalls'] <= 0 or values[2]['occupancy'] >= 8:
        raise ValueError('The intended physical-register limit was not reached before ROB capacity')
    return values


def assessment(pressure, performance):
    lines = [
        '# CPU10 advancement assessment', '',
        'The preparation record validates the earlier simulation evidence below. G007 remains open '
        'until `qualification.json` and its registered proposal additionally validate the complete '
        'G008 formal and G009 external OS prerequisites. No human oral-exam score or physical signoff is assigned.', '',
        '## Mechanism, lifetime and cost', '',
        'CPU10 moves speculative integer/FP values out of CPU9\'s data-in-ROB storage into distinct '
        'physical register files. The speculative map selects the youngest older writer; the committed '
        'map names precise architectural state. The ROB retains destination/stale ownership, completion, '
        'exceptions and program order. Its result-value field remains zero. Retirement updates the '
        'committed map and releases the superseded committed location at the defined safe event.', '',
        'A value can remain live after a newer writer changes the speculative map. A previously renamed '
        'consumer still names the older physical value, and a pending store can retain it as data. '
        'Generation identities prevent stale writeback to a new owner; they cannot recover old data '
        'that was prematurely overwritten. V001, V009 and V010 check these separate identity/data duties.', '',
        'The immutable original lesson in `original-lesson.md.gz` gives the four-instruction x1/x2/x3 '
        'example and its ownership table. It is an instructional derivation, not a newly measured '
        'cycle trace. The final formal prerequisite supplies a separately identified reset-reachable '
        'witness for the annotated teaching trace. The inherited suites supply actual ISA arithmetic.', '',
        'The PRFs remove retirement value copies but add free/owned/busy state, speculative and committed '
        'maps, register ports and lifetime verification. The transparent combinational map/free-set '
        'reconstruction has wiring and selection costs that grow with window and PRF size. More '
        'registers alone cannot remove true dependence chains, the single result bus, finite ROB, '
        'or head-only memory/CSR/device service.', '',
        '## Exact implemented policy', '',
        '| Topic | Supported rule and evidence |',
        '| --- | --- |',
        '| Default geometry | Eight ROB entries and 48 integer/48 FP registers; pressure campaigns deliberately use 36/36 and 33/33 |',
        '| Integer zero | Physical zero is permanently reserved for x0; integer x0 destinations never allocate |',
        '| FP zero | f0 is an ordinary writable name in its own namespace |',
        '| Physical aliases | Move elimination is disabled; copies allocate distinct destinations and V011 checks that baseline |',
        '| Safe release | Committed mappings and surviving unretired destinations protect the exact live set; old sources stay recoverable |',
        '| Recovery | Rebuild maps from the updated committed maps plus surviving ROB prefix, then derive free storage from current ownership |',
        '| Checkpoint terminology | There is no checkpoint stack or historical free-list snapshot; the original allocation-log obligation applies to the implemented live-set reconstruction |',
        '| Delayed replies | Full nonzero 64-bit lifetime identities reject stale responses after physical-index/ROB-slot reuse |',
        '| Token exhaustion/reset | Token exhaustion is asserted, not wrapped; reset is a joint cold reset that cancels old external jobs |',
        '| Optional optimizations | Early release, late allocation, move aliases, predicted wakeup, banked PRFs and operand collectors are disabled extensions |', '',
        'These policy statements retain the original supported-interface exclusions. They do not '
        'turn an enabled feature into an excluded bin or replace required formal evidence with simulation.', '',
        '## Observed tiny-PRF pressure', '',
        'Each run retains an eight-entry ROB and independently checks every free/owned bit, physical '
        'source, committed/speculative mapping and ordered architectural result. Exhaustion counts '
        'are cycles with zero free locations, not distinct tests. Both leak lineages require a '
        'prebranch-owned location to be freed by an older commit, reused after the branch and reclaimed '
        'by recovery. The complete source-bound commands, raw logs and receipts remain in `backlog/`.', '',
        '| PRFs per namespace | Seed | Checks | Integer exhaustion cycles | FP exhaustion cycles | Old sources | Exact leak lineages | Late index reuse |',
        '| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |',
    ]
    for run in pressure.values():
        m = run['metrics']
        lines.append('| ' + ' | '.join(str(m[key]) for key in (
            'integer_regs', 'seed', 'checks', 'integer_exhaustion', 'fp_exhaustion',
            'old_sources', 'snapshot_reuse', 'late_reuse')) + ' |')
    lines += [
        '', '## Mandatory evidence and same-edge interactions', '',
        'All twelve original V rows remain exact. The prior archives retain 2,700 finite backend '
        'cells, 3,630 real execution-output retention cells and twelve real copy cases; the recovery '
        'archive has 36,814 backend cells and 24 actual core/L2 cells. These are separate test domains '
        'with separate observers; their totals are not a percentage of correctness.', '',
        'V003 crosses namespace, exact free counts, retirement count, concurrent completion and offered '
        'dispatch width. V005/V006 add updated committed state, older release, postbranch reuse and '
        'redirect. V007 preserves nested surviving writers. The final G008 prerequisite must prove '
        'the actual same-step transition priorities and all stated reduced obligations under arbitrary '
        'service delay; finite delay representatives cannot substitute for that proof.', '',
        'The full inherited/native campaign contains 56 declared runs and all 57 ordinary native '
        'covergroup bins. G003 requires the exact `CPU10_LIFETIME` and `CPU10_RECOVERY_LEAK` observer '
        'failures, excluded from positive coverage. They test the observers, and are not described as '
        'RTL mutations. G005 separately retains an actual serial-head RTL defect with its exact '
        '`B4_SERIAL` rejection and identical unchanged-source repair replay.', '',
        '## Controlled measurements', '',
        'Each pair runs the same instruction bytes and checks identical retirement records, final '
        'integer/FP state and byte memory with equal memory latency. The control admits one live '
        'instruction; it is a concurrency ablation within CPU10, not a measured CPU9 comparison. '
        'Times are simulated cycles, not physical clock frequency or application throughput.', '',
        '| Workload | Retirements | Concurrent cycles | Serial cycles | Concurrent occupancy | PRF-empty cycles | Allocation stalls |',
        '| ---: | ---: | ---: | ---: | ---: | ---: | ---: |',
    ]
    for normal, serial in zip(performance[::2], performance[1::2]):
        values = [normal['workload'], normal['events'], normal['cycles'], serial['cycles'],
                  normal['occupancy'], normal['physical_empty'], normal['stalls']]
        lines.append('| ' + ' | '.join(map(str, values)) + ' |')
    lines += [
        '', 'Workloads are versions, physical-register pressure, FP versions, serialized memory '
        'and compressed fetch. The pressure fixture reaches zero free integer registers while '
        'only four of eight ROB entries are occupied. This is the intended new resource limit, '
        'not a test that merely fills the ROB. PRF-empty and stall cycles are separate measurements.', '',
        '## Completion and reproduction', '',
        '```sh',
        'python3 tools/cpu10-backlog7-graduation.py prepare-check',
        'python3 tools/cpu10-backlog7-graduation.py record',
        'python3 tools/cpu10-backlog7-graduation.py check',
        'python3 tools/cpu10-backlog7-graduation.py self-test',
        '```', '',
        '`prepare-check` only revalidates the earlier simulation/assessment preparation. `record` '
        'fails until the complete formal/OS prerequisites and annotated actual witness validate, '
        'and writes a proposal without changing the requirements ledger. `check` additionally '
        'requires the exact final proposal to be registered. The final scope is reduced formal '
        'qualification with explicit fair-service progress assumptions and the declared configured '
        'external boot. It is not unrestricted ISA/geometry certification or CDC/RDC, PPA or silicon signoff.', '',
    ]
    return '\n'.join(lines)


def preparation(previous=None):
    previous = prior_archive() if previous is None else previous
    pressure, performance = tiny_prfs(), experiments()
    if hashlib.sha256(gzip.decompress(LESSON.read_bytes())).hexdigest() != LESSON_SHA256:
        raise ValueError('Original CPU10 lesson was altered')
    if read(OUT / 'tiny-prf-witnesses.json') != pressure:
        raise ValueError('Annotated pressure witnesses differ from actual logs')
    if (OUT / 'assessment.md').read_text() != assessment(pressure, performance):
        raise ValueError('Assessment differs from original policy or measured evidence')
    sources = {ROOT / path for path in previous['source_hashes']} | {ROOT / path for path in previous['artifact_hashes']}
    sources.update({SELF, OUT / 'README.md', OUT / 'assessment.md', OUT / 'tiny-prf-witnesses.json',
                    LESSON, PRIOR, ROOT / 'docs/assessment.md', ROOT / 'docs/sources.md'})
    return {
        'schema_version': 1, 'cpu': 10, 'status': 'prepared', 'baseline_commit': BASE,
        'requirements_closed': [], 'remaining_prerequisites': ['CPU10-G008', 'CPU10-G009'],
        'scope': 'Revalidated earlier simulation/assessment evidence only; G007 remains open.',
        'tiny_prf_witnesses': pressure, 'controlled_experiments': performance,
        'prior_archive_sha256': sha(PRIOR), 'ordinary_native_bins': previous['ordinary_native_bins'],
        'source_hashes': {rel(path): sha(path) for path in sorted(sources)},
    }


def prepare():
    OUT.mkdir(parents=True, exist_ok=True)
    if not LESSON.exists():
        raw = (ROOT / 'cores/cpu10/README.md').read_bytes()
        if hashlib.sha256(raw).hexdigest() != LESSON_SHA256:
            raise ValueError('Cannot preserve a changed original CPU10 lesson')
        LESSON.write_bytes(gzip.compress(raw, mtime=0))
    previous = prior_archive()
    pressure, performance = tiny_prfs(), experiments()
    write(OUT / 'tiny-prf-witnesses.json', pressure)
    (OUT / 'assessment.md').write_text(assessment(pressure, performance))
    write(OUT / 'prepared.json', preparation(previous))
    print('PASS CPU10 graduation preparation: original 56-run/57-bin archives and both tiny PRFs; no requirement closed', flush=True)


def prepare_check(quiet=False):
    expected = preparation()
    if read(OUT / 'prepared.json') != expected:
        raise ValueError('CPU10 graduation preparation or its source bindings changed')
    if not quiet:
        print('PASS CPU10 graduation preparation revalidated; G008 and G009 remain mandatory', flush=True)
    return expected


def prerequisite_proposal(original, result, kind, directory, scope):
    identity = original['id']
    if (result['cpu'] != 10 or result['status'] != 'pass' or result['requirements_closed'] != [identity]
            or result['scope'] != scope or not result['cells'] or result.get('unhit')
            or any(not isinstance(value, int) or value <= 0 for value in result['cells'].values())):
        raise ValueError('Incomplete or changed formal/OS prerequisite: ' + identity)
    row = copy.deepcopy(original)
    path, cells = rel(directory / 'results.json'), sorted(result['cells'])
    row.update(status='checked', open=[], inapplicability_reason=None,
               evidence=[{'kind': kind, 'path': path, 'detail': scope}],
               interaction_evidence=[{'interaction': text, 'path': path,
                                      'required_cells': cells, 'hit_cells': cells}
                                     for text in row['required_interactions']])
    return row


def validate_rows(rows, previous, proposals):
    originals = old.wanted_rows(10, previous)
    if (len(rows) != 21 or [row['id'] for row in rows] != [row['id'] for row in originals]
            or set(proposals) != {'CPU10-G008', 'CPU10-G009'}):
        raise ValueError('Changed original CPU10 requirement inventory')
    retained = 0
    for row, original in zip(rows, originals):
        identity = row['id']
        if any(row[key] != original[key] for key in ('id', 'title', 'required_interactions')):
            raise ValueError('Changed original CPU10 contract: ' + identity)
        if identity == IDENTITY:
            if row['status'] not in ('open', 'checked') or row.get('documentary'):
                raise ValueError('Behavioral graduation excluded or made documentary')
            if row['status'] == 'open' and row != original:
                raise ValueError('Original unfinished graduation row changed')
        elif identity in proposals:
            if row != proposals[identity]:
                raise ValueError('Unregistered or incomplete original prerequisite: ' + identity)
        else:
            if row != original or row['status'] != 'checked':
                raise ValueError('One of the eighteen earlier checked rows changed: ' + identity)
            retained += 1
    if retained != 18:
        raise ValueError('Wrong retained original row count')


def obligation_mapping(cells):
    clauses = [
        ('tiny-prf-pressure',
         'Run tiny PRFs only slightly larger than architectural state so lifetime pressure occurs constantly.',
         ['prerequisite/CPU10-V003', 'prerequisite/CPU10-V012'], ['pressure/']),
        ('old-noncurrent-value-protection',
         'Do not conflate “not in the speculative map” with “free.”',
         ['prerequisite/CPU10-V001', 'prerequisite/CPU10-V010', 'prerequisite/CPU10-G008'], ['formal/']),
        ('zero-alias-and-conservation-policy',
         'Use a separate category for permanently reserved zero storage and, if enabled, aliases; conservation assertions must match the actual policy.',
         ['prerequisite/CPU10-V002', 'prerequisite/CPU10-V003', 'prerequisite/CPU10-V011', 'prerequisite/CPU10-G001'], ['formal/']),
        ('all-original-reduced-proof-targets',
         'Reduced proofs cover rename-prefix atomicity, map/source ordering, free-list uniqueness/conservation, stale-destination release, and recovery allocation logs.',
         ['prerequisite/CPU10-G008'], ['formal/']),
        ('arbitrary-delay-safety-and-fair-progress',
         'Safety must hold with arbitrary delayed writeback; liveness adds explicit response fairness.',
         ['prerequisite/CPU10-G008'], ['formal/']),
        ('same-step-event-priorities',
         'Model free/allocate/commit/redirect in one step so event-priority assumptions are not hidden between assertions.',
         ['prerequisite/CPU10-V003', 'prerequisite/CPU10-V005', 'prerequisite/CPU10-V006', 'prerequisite/CPU10-G008'], ['formal/']),
        ('inherited-baseline-and-assessment',
         'Graduate under [assessment](../../docs/assessment.md) with all inherited suites, mandatory baseline bins, and explicit optional-feature status.',
         [], ['prerequisite/', 'native-bin/', 'performance/', 'linux/', 'teaching/']),
        ('required-checker-negatives',
         'Checker-negative experiments include premature old-value reuse and a free-list snapshot leak.',
         ['prerequisite/CPU10-G003', 'checker/lifetime-unit-checker-negative:CPU10_LIFETIME',
          'checker/recovery-leak-unit-checker-negative:CPU10_RECOVERY_LEAK'], []),
        ('explicit-pressure-geometry-and-recovery',
         'Record PRF sizes and checkpoint policy in evidence; a run with abundant registers does not validate exhaustion/reclamation.',
         ['prerequisite/CPU10-V003', 'prerequisite/CPU10-V006', 'prerequisite/CPU10-V007'], ['pressure/']),
        ('historical-and-architectural-provenance',
         'Architectural and historical provenance is in [sources](../../docs/sources.md).',
         ['prerequisite/CPU10-G001'], []),
    ]
    text = original_row(IDENTITY)['required_interactions']
    heading = '## Adversarial and formal closure\n\n'
    if len(text) != 1 or not text[0].startswith(heading):
        raise ValueError('Original G007 heading changed')
    remainder, mapping = text[0][len(heading):], {}
    for name, sentence, explicit, prefixes in clauses:
        if not remainder.startswith(sentence):
            raise ValueError('Unmapped or changed original G007 sentence: ' + name)
        remainder = remainder[len(sentence):].lstrip(' \n')
        required = set(explicit)
        for prefix in prefixes:
            matches = {key for key in cells if key.startswith(prefix)}
            if not matches:
                raise ValueError('Missing original G007 evidence group: ' + prefix)
            required.update(matches)
        if not required or any(cells.get(key, 0) <= 0 for key in required):
            raise ValueError('Unobserved evidence for original G007 sentence: ' + name)
        mapping[name] = {'original_text': sentence, 'required_cells': sorted(required)}
    if remainder:
        raise ValueError('An original G007 sentence has no evidence mapping')
    return mapping


def trace_rows(path, text=None):
    """Read real source observations without inventing unlogged event phases."""
    top = 'cpu10_backlog7_reach'
    widths = {'rst': 1, 'sent': 4, 'retired': 4, 'dut.count_q': 32,
              'dut.queue_q<0>': 1195, 'dut.queue_q<1>': 1195,
              'dut.token_q': 64, 'dut.order_q': 64, 'dut.integer_free_q': 34,
              'dut.fp_free_q': 34, 'dut.integer_busy_q': 34, 'dut.fp_busy_q': 34}
    for namespace in ('integer', 'fp'):
        for name in range(4):
            widths[f'dut.{namespace}_commit_q<{name}>'] = 8
        for physical in range(34):
            widths[f'dut.{namespace}_data_q<{physical}>'] = 64
            widths[f'dut.{namespace}_owner_q<{physical}>'] = 64
    scopes, ids, values, rows, fresh = [], {}, {}, [], set()
    timestamp = None

    def sample():
        if timestamp is not None and timestamp % 10 == 0 and fresh == set(widths):
            rows.append({'step': timestamp // 10, **values})

    text = Path(path).read_text() if text is None else text
    for line in text.splitlines():
        fields = line.split()
        if not fields:
            continue
        if fields[0] == '$scope':
            scopes.append(fields[2])
        elif fields[0] == '$upscope':
            if not scopes:
                raise ValueError('Malformed formal witness scope')
            scopes.pop()
        elif fields[0] == '$var' and scopes and scopes[0] == top:
            name = '.'.join(scopes[1:] + [fields[4]])
            if name in widths:
                if int(fields[2]) != widths[name] or name in ids.values():
                    raise ValueError('Formal teaching signal layout changed: ' + name)
                ids[fields[3]] = name
        elif fields[0].startswith('#'):
            sample()
            fresh.clear()
            timestamp = int(fields[0][1:])
        elif len(fields) == 2 and fields[0].startswith('b') and fields[1] in ids:
            bits = fields[0][1:]
            if not set(bits) <= {'0', '1'}:
                raise ValueError('Undefined formal teaching observation')
            name = ids[fields[1]]
            if len(bits) > widths[name]:
                raise ValueError('Oversized formal teaching observation')
            values[name] = int(bits, 2)
            fresh.add(name)
        elif fields[0][0] in '01' and fields[0][1:] in ids:
            name = ids[fields[0][1:]]
            if widths[name] != 1:
                raise ValueError('Non-scalar formal teaching observation')
            values[name] = int(fields[0][0])
            fresh.add(name)
    sample()
    if set(ids.values()) != set(widths) or len(rows) < 3:
        raise ValueError('Missing actual formal teaching observations')
    if [row['step'] for row in rows] != list(range(len(rows))):
        raise ValueError('Missing or duplicated actual formal steps')
    if rows[0]['rst'] != 0 or any(row['rst'] != 1 for row in rows[1:]):
        raise ValueError('Teaching witness is not one continuous cold-reset execution')
    if [rows[1][key] for key in ('sent', 'retired', 'dut.count_q', 'dut.token_q', 'dut.order_q')] != [0, 0, 0, 1, 0]:
        raise ValueError('Teaching reset did not establish the real empty state')
    # The frontend removes unused speculative-map state in this reachability
    # model. Derive the teaching name from observed committed maps and live ROB
    # destinations, and label that derivation instead of inventing a VCD signal.
    layout = module('cpu10_teaching_layout', 'tools/cpu10-backlog7-formal-progress.py').layouts()
    fields = layout['types']['entry_t']['fields']

    def field(value, name):
        item = fields[name]
        return (value >> item['lo']) & ((1 << item['width']) - 1)

    for row in rows[1:]:
        owners = []
        for slot in range(2):
            value = row[f'dut.queue_q<{slot}>']
            if not field(value, 'valid'):
                continue
            owner = {name: field(value, name) for name in
                     ('token', 'issued', 'done', 'destination_valid', 'destination_physical',
                      'uop.destination_fp', 'uop.destination')}
            if owner['token'] == 0 or (owner['destination_valid'] and owner['destination_physical'] >= 34):
                raise ValueError('Invalid observed live teaching owner')
            owner['sources'] = []
            for source in range(3):
                if not (field(value, 'uop.source_used') >> source) & 1:
                    continue
                physical = (field(value, 'source_physical') >> (8 * source)) & 255
                if physical >= 34:
                    raise ValueError('Observed teaching source physical name out of bounds')
                owner['sources'].append({
                    'operand': source,
                    'namespace': 'fp' if (field(value, 'uop.source_fp') >> source) & 1 else 'integer',
                    'architectural_name': (field(value, 'uop.source_reg') >> (5 * source)) & 31,
                    'physical': physical,
                    'captured_token': (field(value, 'source_token') >> (64 * source)) & ((1 << 64) - 1),
                })
            owners.append(owner)
        if len(owners) != row['dut.count_q'] or len({item['token'] for item in owners}) != len(owners):
            raise ValueError('Actual teaching live-owner inventory changed')
        row['observed_live_owners'] = sorted(owners, key=lambda item: item['token'])
        for namespace in ('integer', 'fp'):
            for name in range(4):
                writers = [owner for owner in owners if owner['destination_valid']
                           and owner['uop.destination_fp'] == (namespace == 'fp')
                           and owner['uop.destination'] == name]
                row[f'replay.{namespace}_map<{name}>'] = (
                    max(writers, key=lambda item: item['token'])['destination_physical'] if writers
                    else row[f'dut.{namespace}_commit_q<{name}>'])
    for namespace in ('integer', 'fp'):
        reset = rows[1]
        if reset[f'dut.{namespace}_free_q'] != (3 << 32) or reset[f'dut.{namespace}_busy_q'] != 0:
            raise ValueError('Teaching reset free/busy state is not the defined two-spare PRF')
        for name in range(4):
            if reset[f'replay.{namespace}_map<{name}>'] != name or reset[f'dut.{namespace}_commit_q<{name}>'] != name:
                raise ValueError('Teaching reset architectural maps are not identity maps')
        if any(reset[f'dut.{namespace}_{field}_q<{physical}>'] != 0
               for field in ('data', 'owner') for physical in range(34)):
            raise ValueError('Teaching reset left stale physical values/owners')
    for row in rows[1:]:
        if (row['replay.integer_map<0>'] or row['dut.integer_commit_q<0>']
                or row['dut.integer_data_q<0>'] or row['dut.integer_owner_q<0>']
                or row['dut.integer_busy_q'] & 1 or row['dut.integer_free_q'] & 1):
            raise ValueError('Reserved integer zero is not preserved in the actual trace')
        if not 0 <= row['dut.count_q'] <= 2:
            raise ValueError('Teaching witness changed the reduced ROB geometry')
    return rows


def teaching_trace(formal_result):
    """Select a validated cover that visibly changes naming and committed state.

    The formal driver has already checked every selected run and VCD hash. This
    second reader requires observable map divergence, a committed-map update and
    protection of both physical versions. It uses no guessed instruction values
    and does not label a VCD step as an unmeasured CPU clock/ISA instruction.
    """
    candidates = []
    runs = formal_result.get('runs', [])
    for run in sorted(runs, key=lambda value: (value['name'] != 'cover-08-source-after-producer-retirement', value['name'])):
        if run.get('kind') != 'cover':
            continue
        witnesses = run.get('witness_hashes', {})
        if len(witnesses) != 1:
            raise ValueError('Accepted teaching cover needs its exact source VCD')
        name, digest = next(iter(witnesses.items()))
        path = ROOT / name
        if Path(name).is_absolute() or '..' in Path(name).parts or sha(path) != digest:
            raise ValueError('Selected accepted formal witness changed')
        observed = trace_rows(path)
        for namespace in ('integer', 'fp'):
            for architectural in range(1 if namespace == 'integer' else 0, 4):
                timeline = []
                divergence, commit_changes = [], []
                for row in observed[1:]:
                    spec = row[f'replay.{namespace}_map<{architectural}>']
                    committed = row[f'dut.{namespace}_commit_q<{architectural}>']
                    free = row[f'dut.{namespace}_free_q']
                    busy = row[f'dut.{namespace}_busy_q']
                    if not (0 <= spec < 34 and 0 <= committed < 34):
                        raise ValueError('Teaching witness physical map is out of bounds')
                    if free & (1 << spec) or free & (1 << committed):
                        raise ValueError('Teaching witness freed a mapped physical location')
                    item = {
                        'step': row['step'], 'sent': row['sent'], 'retired': row['retired'],
                        'occupancy': row['dut.count_q'], 'speculative_physical': spec,
                        'committed_physical': committed, 'speculative_busy': bool(busy & (1 << spec)),
                        'speculative_owner': row[f'dut.{namespace}_owner_q<{spec}>'],
                        'committed_owner': row[f'dut.{namespace}_owner_q<{committed}>'],
                        'speculative_value': None if busy & (1 << spec) else row[f'dut.{namespace}_data_q<{spec}>'],
                        'committed_value': row[f'dut.{namespace}_data_q<{committed}>'],
                        'free_physical': [physical for physical in range(34) if free & (1 << physical)],
                        'observed_live_owners': row['observed_live_owners'],
                    }
                    live_tokens = {owner['token'] for owner in row['observed_live_owners']}
                    retained = []
                    for owner in row['observed_live_owners']:
                        for source in owner['sources']:
                            if (source['namespace'] == namespace and source['architectural_name'] == architectural
                                    and source['captured_token'] != 0 and source['captured_token'] not in live_tokens):
                                physical = source['physical']
                                if free & (1 << physical) or row[f'dut.{namespace}_owner_q<{physical}>'] != source['captured_token']:
                                    raise ValueError('Teaching consumer lost its retired producer generation')
                                retained.append({'consumer_token': owner['token'], **source})
                    item['retired_producer_sources'] = retained
                    if spec != committed:
                        divergence.append(row['step'])
                    if timeline and timeline[-1]['committed_physical'] != committed:
                        commit_changes.append(row['step'])
                    timeline.append(item)
                if not divergence or not commit_changes:
                    continue
                retention_steps = [row['step'] for row in timeline if row['retired_producer_sources']]
                if run['name'] == 'cover-08-source-after-producer-retirement' and not retention_steps:
                    continue
                candidates.append({
                    'cover': run['name'], 'vcd': name, 'vcd_sha256': digest,
                    'geometry': {'rob_entries': 2, 'integer_registers': 34, 'fp_registers': 34},
                    'namespace': namespace, 'architectural_name': architectural,
                    'formal_steps': len(observed), 'map_divergence_steps': divergence,
                    'committed_map_change_steps': commit_changes, 'timeline': timeline,
                    'retired_producer_source_steps': retention_steps,
                })
    if not candidates:
        raise ValueError('No accepted formal trace exhibits protected speculative/committed versions and commitment')
    selected = candidates[0]
    return {
        'schema_version': 1, 'cpu': 10, 'kind': 'accepted-reset-reachable-formal-teaching-trace',
        'scope': 'Actual reduced-backend observations with opaque FU values; formal steps are not full-core ISA cycles. '
                 'The speculative name is derived from observed committed maps and youngest live ROB destinations; '
                 'the optimized-away speculative-map flop is not claimed as an observed signal. '
                 'The older committed location stays protected during speculative-map divergence. '
                 'The complete formal validator, not this illustrative extraction, establishes safety/progress.',
        **selected,
    }


def trace_markdown(trace):
    prefix = 'x' if trace['namespace'] == 'integer' else 'f'
    lines = [
        '# CPU10 annotated physical-register witness', '',
        f"This is the accepted `{trace['cover']}` reset-reachable source witness, showing `{prefix}{trace['architectural_name']}`. "
        'It retains two ROB entries and 34 locations per namespace. The complete source VCD and digest '
        'are recorded in `formal-teaching-trace.json`. Values come from the actual reduced backend and '
        'its opaque FU response contract; they are not claimed RISC-V instruction results.', '',
        'The committed locations, physical values, free/busy masks and live ROB entries are observed '
        'directly in the VCD. The speculative location is derived by replaying the recorded live '
        'destinations over the committed map, taking the youngest owner for this name. The '
        'reachability model optimizes away the unused speculative-map flop; no value for that '
        'unrecorded signal is invented. Packed entry fields are derived from the unchanged '
        'production type declarations.', '',
        'Reset step 0 precedes the table. Step 1 must be the empty reset state with initial identity '
        'maps, token 1 and retirement order 0. Every shown state preserves permanently reserved '
        'integer zero. The selected architectural name must exhibit both distinct speculative/committed '
        'locations and an actual committed-map change. Neither mapped location may be free.', '',
        '| Formal step | Occupancy | Sent / retired | Replayed speculative location | Ready speculative value | Committed location | Committed value | Free locations |',
        '| ---: | ---: | ---: | ---: | --- | ---: | --- | --- |',
    ]
    for row in trace['timeline']:
        value = 'busy' if row['speculative_busy'] else f"0x{row['speculative_value']:016x}"
        cells = [str(row['step']), str(row['occupancy']), f"{row['sent']} / {row['retired']}",
                 f"p{row['speculative_physical']}", value, f"p{row['committed_physical']}",
                 f"0x{row['committed_value']:016x}", ', '.join(f'p{p}' for p in row['free_physical']) or 'none']
        lines.append('| ' + ' | '.join(cells) + ' |')
    lines += [
        '', 'The speculative and committed maps diverge at formal steps '
        + ', '.join(map(str, trace['map_divergence_steps'])) + '. Both locations stay out of the free set. '
        'A newer speculative name therefore does not make the older committed value reclaimable. '
        'A busy new location has no consumable value yet; the table deliberately reports it as busy.', '',
        'The committed map changes at formal steps '
        + ', '.join(map(str, trace['committed_map_change_steps'])) + '. The old location becomes '
        'eligible for release only after the actual ownership transition, subject to surviving uses. '
        'The independent induction and lifetime properties cover all stated reduced transitions; '
        'this one witness demonstrates reachability and supplies a reproducible teaching example.', '',
        'These are formal transition steps. No unrecorded dispatch, completion or broadcast timestamp '
        'is inferred from the table, and this witness does not replace inherited ISA/memory execution.', '',
    ]
    if trace['retired_producer_source_steps']:
        examples = [row for row in trace['timeline'] if row['retired_producer_sources']]
        item = examples[0]['retired_producer_sources'][0]
        lines += [
            f"At formal step {examples[0]['step']}, live consumer token {item['consumer_token']} still "
            f"captures producer token {item['captured_token']} in physical location p{item['physical']}, "
            'although that producer is no longer in the live ROB. The recorded owner and free mask '
            'confirm that this physical generation remains protected. The same observation is present '
            'at steps ' + ', '.join(map(str, trace['retired_producer_source_steps'])) + '. This is the '
            'specific old-source lifetime case demonstrated by this accepted cover.', '',
        ]
    return '\n'.join(lines)


def snapshot():
    previous = prior_archive()
    prepared = preparation(previous)
    if read(OUT / 'prepared.json') != prepared:
        raise ValueError('Graduation preparation changed')
    formal = module('cpu10_graduation_formal', 'tools/cpu10-backlog7-formal-completion.py')
    boot = module('cpu10_graduation_boot', 'tools/cpu08-10-backlog7-boot.py')
    f, b = formal.check(quiet=True), boot.check(10, quiet=True)
    proposals = {}
    for identity, result, kind, directory, scope in (
            ('CPU10-G008', f, 'formal', formal.OUT, formal.SCOPE),
            ('CPU10-G009', b, 'coverage', boot.location(10), BOOT_SCOPE)):
        candidate = prerequisite_proposal(original_row(identity), result, kind, directory, scope)
        if read(directory / 'proposed-rows.json') != [candidate]:
            raise ValueError('Changed complete prerequisite proposal: ' + identity)
        proposals[identity] = candidate
    rows = read(LEDGER)['requirements']
    validate_rows(rows, previous, proposals)
    # This is an actual accepted formal witness. The formal validator must
    # rederive its observations from the reset-reachable source trace.
    trace = teaching_trace(f)
    if not trace or read(OUT / 'formal-teaching-trace.json') != trace:
        raise ValueError('Annotated actual formal witness is absent or changed')
    if (OUT / 'teaching-trace.md').read_text() != trace_markdown(trace):
        raise ValueError('Teaching annotations differ from the accepted actual witness')
    cells, prerequisites = {}, {}
    sources = {ROOT / path for path in prepared['source_hashes']}
    sources.update({OUT / 'prepared.json', OUT / 'formal-teaching-trace.json', OUT / 'teaching-trace.md',
                    formal.SELF, boot.SELF})
    for row in rows:
        if row['id'] == IDENTITY:
            continue
        audit.validate_checked(row, 10)
        paths = sorted({entry['path'] for entry in row['evidence']}
                       | {entry['path'] for entry in row.get('interaction_evidence', [])})
        sources.update(ROOT / path for path in paths)
        measured = sum(len(entry['required_cells']) for entry in row.get('interaction_evidence', []))
        prerequisites[row['id']] = {'row_fingerprint': fingerprint(row), 'evidence': paths,
                                   'measured_cells': measured, 'documentary': bool(row.get('documentary'))}
        cells['prerequisite/' + row['id']] = max(1, measured)
    if len(prerequisites) != 20 or sum('-V' in key for key in prerequisites) != 12:
        raise ValueError('An original graduation prerequisite is missing')
    native = {key.split('/native-bin/', 1)[1]: count for key, count in previous['cells'].items()
              if key.startswith('CPU10-G002/native-bin/')}
    if len(native) != 57 or previous['ordinary_native_bins'] != 57 or any(count <= 0 for count in native.values()):
        raise ValueError('A mandatory ordinary native bin is missing')
    cells.update({'native-bin/' + key: count for key, count in native.items()})
    for label, result in (('formal', f), ('linux', b)):
        cells.update({label + '/' + key: count for key, count in result['cells'].items()})
        sources.update(ROOT / path for path in result['source_hashes'])
        sources.update(ROOT / path for path in result.get('artifact_hashes', {}))
    for name, run in prepared['tiny_prf_witnesses'].items():
        for field in ('integer_exhaustion', 'fp_exhaustion', 'old_sources', 'snapshot_reuse', 'late_reuse'):
            cells[f'pressure/{name}/{field}'] = run['metrics'][field]
    for key, count in previous['cells'].items():
        if key.startswith('CPU10-G006/'):
            cells['performance/' + key.removeprefix('CPU10-G006/')] = count
    controls = read(ROOT / 'cores/cpu10/verification/backlog/results.json')
    for name in ('lifetime-unit-checker-negative:CPU10_LIFETIME',
                 'recovery-leak-unit-checker-negative:CPU10_RECOVERY_LEAK'):
        if controls['cells'].get(name, 0) <= 0:
            raise ValueError('Required original checker failure absent: ' + name)
        cells['checker/' + name] = controls['cells'][name]
    cells['teaching/accepted-reset-reachable-formal-trace'] = 1
    for directory in ('backlog', 'backlog2', 'backlog3', 'backlog4', 'backlog7/formal', 'backlog7/boot'):
        sources.update(path for path in (ROOT / 'cores/cpu10/verification' / directory).rglob('*')
                       if path.is_file() and '__pycache__' not in path.parts)
    return {
        'schema_version': 1, 'cpu': 10, 'status': 'pass', 'baseline_commit': BASE,
        'requirements_closed': [IDENTITY], 'scope': SCOPE, 'retained_prior_rows': 18,
        'original_contracts': {row['id']: {key: row[key] for key in ('id', 'title', 'required_interactions')}
                               for row in rows},
        'prerequisites': prerequisites, 'ordinary_native_bins': native,
        'tiny_prf_witnesses': prepared['tiny_prf_witnesses'],
        'controlled_experiments': prepared['controlled_experiments'],
        'formal_teaching_trace': trace, 'obligation_mapping': obligation_mapping(cells),
        'cells': dict(sorted(cells.items())), 'defined': len(cells), 'unhit': [],
        'source_hashes': {rel(path): sha(path) for path in sorted(sources)},
    }


def proposed(result):
    row = copy.deepcopy(original_row(IDENTITY))
    path, cells = rel(OUT / 'qualification.json'), sorted(result['cells'])
    row.update(status='checked', open=[], inapplicability_reason=None,
               evidence=[{'kind': 'coverage', 'path': path, 'detail': result['scope']},
                         {'kind': 'source', 'path': rel(OUT / 'assessment.md'),
                          'detail': 'Original assessment criteria, explicit tiny-PRF/zero/alias/recovery policy, actual pressure witnesses and controlled equal-architecture measurements.'}],
               interaction_evidence=[{'interaction': text, 'path': path,
                                      'required_cells': cells, 'hit_cells': cells}
                                     for text in row['required_interactions']])
    row.pop('documentary', None)
    return row


def validate_record(value, expected):
    if value != expected:
        raise ValueError('Changed or incomplete original CPU10 graduation evidence')


def record():
    formal = module('cpu10_graduation_formal_record', 'tools/cpu10-backlog7-formal-completion.py')
    result = formal.check(quiet=True)
    trace = teaching_trace(result)
    write(OUT / 'formal-teaching-trace.json', trace)
    (OUT / 'teaching-trace.md').write_text(trace_markdown(trace))
    result = snapshot()
    write(OUT / 'qualification.json', result)
    proposal = proposed(result)
    audit.validate_checked(proposal, 10)
    write(OUT / 'proposed-rows.json', [proposal])
    print('PASS CPU10 complete original-contract G007 proposal; ledger registration is separate', flush=True)


def check(data=None, quiet=False):
    value = read(OUT / 'qualification.json') if data is None else data
    validate_record(value, snapshot())
    proposal = proposed(value)
    if read(OUT / 'proposed-rows.json') != [proposal]:
        raise ValueError('Canonical complete graduation proposal changed')
    row = next(item for item in read(LEDGER)['requirements'] if item['id'] == IDENTITY)
    if row != proposal:
        raise ValueError('Complete original-contract G007 proposal is not registered')
    audit.validate_checked(row, 10)
    if not quiet:
        print('PASS CPU10-G007: all 21 original requirements; 18 earlier rows unchanged; '
              '57/57 native bins; 33/33 and 36/36 pressure; ten original clauses; '
              'complete actual-source formal and two-hart OS prerequisites', flush=True)
    return value


def self_test():
    expected = snapshot()
    value = read(OUT / 'qualification.json')
    validate_record(value, expected)
    previous = read(PRIOR)
    proposals = {identity: read(ROOT / f'cores/cpu10/verification/backlog7/{directory}/proposed-rows.json')[0]
                 for identity, directory in (('CPU10-G008', 'formal'), ('CPU10-G009', 'boot'))}
    rows = read(LEDGER)['requirements']
    validate_rows(rows, previous, proposals)
    if next(row for row in rows if row['id'] == IDENTITY) != proposed(value):
        raise ValueError('Self-test requires the exact registered final graduation')
    rejected = 0

    def reject(callback):
        nonlocal rejected
        try:
            callback()
        except (ValueError, KeyError, TypeError, IndexError):
            rejected += 1
        else:
            raise ValueError('Damaged CPU10 graduation evidence accepted')

    for key, item in (
            ('status', 'prepared'), ('requirements_closed', []), ('scope', 'unrestricted correctness'),
            ('baseline_commit', 'wrong'), ('retained_prior_rows', 17), ('source_hashes', {}),
            ('original_contracts', {}), ('prerequisites', {}), ('ordinary_native_bins', {}),
            ('tiny_prf_witnesses', {}), ('controlled_experiments', []), ('formal_teaching_trace', {}),
            ('obligation_mapping', {}), ('cells', {}), ('defined', 0), ('unhit', ['missing'])):
        damaged = copy.deepcopy(value)
        damaged[key] = item
        reject(lambda: validate_record(damaged, expected))
    for field, item in (('title', 'weakened'), ('required_interactions', []),
                        ('evidence', []), ('status', 'not_applicable')):
        damaged = copy.deepcopy(rows)
        damaged[0][field] = item
        reject(lambda: validate_rows(damaged, previous, proposals))
    reject(lambda: validate_rows(rows[:-1], previous, proposals))
    reject(lambda: validate_rows(rows + [rows[0]], previous, proposals))
    for identity in ('CPU10-G008', 'CPU10-G009'):
        damaged = copy.deepcopy(rows)
        row = next(item for item in damaged if item['id'] == identity)
        row['interaction_evidence'][0]['required_cells'] = []
        row['interaction_evidence'][0]['hit_cells'] = []
        reject(lambda: validate_rows(damaged, previous, proposals))
    for field, item in (('required_interactions', ['partial graduation']), ('documentary', True),
                        ('status', 'not_applicable')):
        damaged = copy.deepcopy(rows)
        next(item for item in damaged if item['id'] == IDENTITY)[field] = item
        reject(lambda: validate_rows(damaged, previous, proposals))
    for prefix in ('formal/', 'linux/', 'pressure/', 'native-bin/', 'performance/', 'teaching/'):
        damaged = {key: count for key, count in value['cells'].items() if not key.startswith(prefix)}
        reject(lambda: obligation_mapping(damaged))
    for name in ('checker/lifetime-unit-checker-negative:CPU10_LIFETIME',
                 'checker/recovery-leak-unit-checker-negative:CPU10_RECOVERY_LEAK'):
        damaged = dict(value['cells'])
        del damaged[name]
        reject(lambda: obligation_mapping(damaged))
    path = ROOT / value['formal_teaching_trace']['vcd']
    raw = path.read_text()
    line = next(line for line in raw.splitlines() if line.startswith('$var ') and 'integer_free_q' in line)
    reject(lambda: trace_rows(path, raw.replace(line + '\n', '', 1)))
    reject(lambda: trace_rows(path, raw.replace('cpu10_backlog7_reach', 'foreign_teaching_top', 1)))
    reject(lambda: trace_rows(path, raw.replace('#10\n', '#11\n', 1)))
    print('PASS CPU10 graduation damaged-record/contract/prerequisite controls=' + str(rejected), flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['prepare', 'prepare-check', 'record', 'check', 'self-test'])
    args = parser.parse_args()
    {'prepare': prepare, 'prepare-check': prepare_check, 'record': record,
     'check': check, 'self-test': self_test}[args.action]()
