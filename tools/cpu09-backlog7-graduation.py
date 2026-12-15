#!/usr/bin/env python3
"""Compose CPU09-G007 from complete, source-bound archived executions.

This gate rechecks CPU9's original regression, ordinary native bins, finite
interaction products, actual-source formal proofs and two-hart OS execution.
It never starts a simulator or solver and does not execute the historical CPU8
publication. No earlier result, requirement wording or acceptance rule changes.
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
OUT = ROOT / 'cores/cpu09/verification/backlog7/graduation'
LEDGER = ROOT / 'cores/cpu09/verification/requirements.json'
BASE = '38bb58a2c8a861508a74c2753fefc916e8817758'
IDENTITY = 'CPU09-G007'
PRIOR = ROOT / 'cores/cpu09/verification/backlog4/coverage.json'
LESSON = ROOT / 'verification/cpu09-completion/baseline-files/cores/cpu09/README.md.gz'
LESSON_SHA256 = '2bc591fe2a25565b409b1098df4e7f9d160875e610ede37364cab4bcfb776d8f'
PHASES = ('dispatch', 'issue', 'completion', 'broadcast', 'retire')
SCOPE = (
    'All twelve original scenario requirements and all eight other original gates are required. '
    'The eighteen earlier checked rows remain exactly unchanged; complete inherited/native/ISA/SMP '
    'archives, 56 canonical runs across seven tiers and all 57 ordinary native bins are revalidated. '
    'The unchanged actual CPU9 backend supplies 5184 simultaneous recovery products at four/eight '
    'entries and six archived five-phase traces. Original map-clear/generation checker failures and '
    'actual RTL mutations, failure/repair replay, five equal-retirement-trace performance pairs, '
    'complete reduced formal safety/nonvacuity/fair-progress qualification and actual two-hart '
    'OpenSBI/Linux execution remain prerequisites. Every sentence of the unchanged original G007 '
    'maps to validated evidence. Circular-slot reuse retains full lifetime comparisons; 64-bit '
    'token exhaustion remains asserted rather than wrapped. This is archived curriculum '
    'qualification, not a new simulation/proof run, unrestricted ISA/geometry proof, human '
    'oral-exam grade, or physical signoff.')


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, ROOT / path)
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


old = module('cpu09_graduation_prior', 'tools/cpu07-10-backlog4-closures.py')
formal = module('cpu09_graduation_formal', 'tools/cpu09-backlog7-formal-drain.py')
boot = module('cpu09_graduation_boot', 'tools/cpu08-10-backlog7-boot.py')
adversarial = module('cpu09_graduation_adversarial', 'tools/cpu09-backlog7-adversarial.py')
audit = module('cpu09_graduation_audit', 'tools/coverage-audit.py')
PREREQUISITE_SCOPES = {
    'CPU09-G008': formal.SCOPE,
    'CPU09-G009': (
        'One cold boot of unchanged production RTL through OpenSBI 1.6 and Linux 6.12.60 to checked userspace. '
        'The exact clock-only simulator resumes an unbroken checkpoint chain; no CPU model or warm guest is '
        'substituted. SMP guests pin processes to both harts, independently check getcpu, and verify the shared atomic '
        'sum of 1024. Per-hart S/U retirement, Sv39, traps, normal simulator exit and a named malformed-DTB input '
        'negative are required. This is external integration evidence, separate from protocol/order coverage, formal '
        'proof, graduation and physical signoff.'),
}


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
    return next(row for row in old.baseline(9)['requirements'] if row['id'] == identity)


def prerequisite_proposal(original, result, kind, directory):
    """Rebuild the same exact formal/OS proposal as the publication checker."""
    identity = original['id']
    if (result['cpu'] != 9 or result['status'] != 'pass' or result['requirements_closed'] != [identity]
            or result['scope'] != PREREQUISITE_SCOPES[identity]):
        raise ValueError('Wrong formal/OS prerequisite identity or reviewed scope')
    row = copy.deepcopy(original)
    path, cells = rel(directory / 'results.json'), sorted(result['cells'])
    row.update(status='checked', open=[], inapplicability_reason=None,
               evidence=[{'kind': kind, 'path': path, 'detail': result['scope']}],
               interaction_evidence=[{'interaction': text, 'path': path,
                                      'required_cells': cells, 'hit_cells': cells}
                                     for text in row['required_interactions']])
    return row


def validate_rows(rows, previous, proposals):
    """Keep all original obligations and eighteen already checked rows exact."""
    originals = old.wanted_rows(9, previous)
    if [row['id'] for row in rows] != [row['id'] for row in originals]:
        raise ValueError('Original CPU9 requirement inventory or order changed')
    if len(rows) != 21 or set(proposals) != {'CPU09-G008', 'CPU09-G009'}:
        raise ValueError('Missing original CPU9 prerequisites')
    retained = 0
    for row, original in zip(rows, originals):
        identity = row['id']
        if any(row[key] != original[key] for key in ('id', 'title', 'required_interactions')):
            raise ValueError('Original CPU9 contract changed: ' + identity)
        if identity == IDENTITY:
            if row['status'] not in ('open', 'checked') or row.get('documentary'):
                raise ValueError('Behavioral graduation was excluded or made documentary')
            if row['status'] == 'open' and row != original:
                raise ValueError('Unfinished original graduation row changed')
        elif identity in proposals:
            if row != proposals[identity]:
                raise ValueError('Formal/OS prerequisite is not its complete canonical proposal: ' + identity)
        else:
            if row != original or row['status'] != 'checked':
                raise ValueError('A previously checked original row changed: ' + identity)
            retained += 1
    if retained != 18:
        raise ValueError('Wrong previously checked CPU9 requirement count')
    return originals


def obligation_mapping(cells):
    # Consume every exact sentence in sequence. Missing, weakened or appended
    # wording fails instead of silently dropping a requirement from this map.
    clauses = [
        ('distinct-version-data',
         'Assign distinct data to successive versions; tests with equal values cannot expose wrong-producer selection.',
         ['prerequisite/CPU09-V001', 'prerequisite/CPU09-V002'], ['adversarial/']),
        ('circular-reuse-short-queues-and-congestion',
         'Force tag wraparound, short queue sizes, and result congestion.',
         ['prerequisite/CPU09-V004', 'prerequisite/CPU09-V005', 'prerequisite/CPU09-V006',
          'prerequisite/CPU09-V009', 'formal/cover/result-contention',
          'formal/cover/stale-equal-low-index-rejected'], ['adversarial/']),
        ('simultaneous-dispatch-broadcast-and-squash',
         'Cross simultaneous dispatch/broadcast with a squash of either the producer or consumer, preserving the correct older-survivor cases.',
         ['prerequisite/CPU09-V002', 'prerequisite/CPU09-V008', 'prerequisite/CPU09-V009'], ['adversarial/']),
        ('formal-maps-ownership-delivery-clear-and-faults',
         'Formal targets include map correctness relative to surviving program order, unique ROB ownership, value delivery only to matching source versions, conditional map clear, and oldest-fault precision.',
         ['prerequisite/CPU09-G008', 'formal/induction/integer-producer-map',
          'formal/induction/fp-producer-map', 'formal/induction/unique-rob-owner',
          'formal/consequence/matching-value-delivery', 'formal/consequence/conditional-map-clear',
          'formal/consequence/precise-architectural-effects', 'formal/cover/oldest-fault-after-prefix'], []),
        ('arbitrary-delay-safety-and-fair-progress',
         'Model arbitrary result latency for safety, then use explicit fair-service assumptions for liveness.',
         ['prerequisite/CPU09-G008', 'formal/consequence/drain-rank-nonincreasing',
          'formal/consequence/drain-rank-strict-service', 'formal/consequence/round-robin-service',
          'formal/certificate/reset-reachable-six-owner-drain'], ['formal/induction/']),
        ('arbitration-loser-retention',
         'Check station entries remain eligible after losing arbitration rather than disappearing.',
         ['prerequisite/CPU09-V004', 'prerequisite/CPU09-V005', 'prerequisite/CPU09-V007',
          'formal/consequence/stalled-request-retention', 'formal/consequence/live-owner-conservation',
          'formal/cover/result-contention'], ['adversarial/']),
        ('inherited-scenarios-and-assessment',
         'Graduate with inherited architecture/platform suites, all required scenario bins, and [assessment](../../docs/assessment.md).',
         [], ['prerequisite/', 'native-bin/', 'performance/', 'linux/']),
        ('specific-checker-rejections',
         'Demonstrate checker rejection of a premature map clear and one missing generation comparison.',
         ['prerequisite/CPU09-G003', 'formal/actual-rtl-negative/bad-map-clear',
          'formal/actual-rtl-negative/bad-lifetime', 'formal/repaired/map-clear',
          'formal/repaired/lifetime', 'checker/map-clear-unit-checker-negative:CPU09_MAP_CLEAR',
          'checker/missing_lifetime_comparison:actual_rtl_mutation'], []),
        ('separate-five-phases',
         'Archive traces that separate dispatch, issue, completion, broadcast, and retirement, so performance explanations remain testable.',
         ['prerequisite/CPU09-G006'], ['trace/', 'performance/']),
        ('historical-and-modern-sources',
         'See [sources](../../docs/sources.md) for historical and modern references.',
         ['prerequisite/CPU09-G001'], []),
    ]
    text = original_row(IDENTITY)['required_interactions']
    heading = '## Recovery and closure\n\n'
    if len(text) != 1 or not text[0].startswith(heading):
        raise ValueError('Original G007 recovery heading changed')
    remainder, mapping = text[0][len(heading):], {}
    for name, sentence, explicit, prefixes in clauses:
        if not remainder.startswith(sentence):
            raise ValueError('Original G007 sentence changed or missing: ' + name)
        remainder = remainder[len(sentence):].lstrip(' \n')
        required = set(explicit)
        for prefix in prefixes:
            matching = {cell for cell in cells if cell.startswith(prefix)}
            if not matching:
                raise ValueError('Missing validated G007 evidence group: ' + prefix)
            required.update(matching)
        if not required or any(cells.get(cell, 0) <= 0 for cell in required):
            raise ValueError('Original G007 sentence has unobserved evidence: ' + name)
        mapping[name] = {'original_text': sentence, 'required_cells': sorted(required)}
    if remainder:
        raise ValueError('An original G007 sentence has no evidence mapping')
    return mapping


def phase_traces(record):
    """Extract six small teaching samples from the already checked raw traces.

    The complete six traces remain in their original compressed execution logs.
    These samples copy actual events for one fully observed lifetime per trace.
    They do not synthesize missing phases or claim execution-unit arithmetic.
    """
    traces = {}
    for run, entries in zip(record['runs'][:2], (4, 8)):
        if run['name'] != f'positive-{entries}':
            raise ValueError('Wrong phase-trace execution geometry')
        text = adversarial.s.raw(run['log'])
        parts = re.split(r'^CPU09_B7_ADV_TRACE_BEGIN key=(\S+)\n', text, flags=re.M)
        if len(parts) != 7:
            raise ValueError('Three complete phase traces per geometry are required')
        for index in range(1, len(parts), 2):
            key, body = parts[index:index + 2]
            body = body.split('CPU09_B7_ADV_TRACE_END', 1)[0]
            events = re.findall(r'^CPU09_B7_ADV_TRACE phase=(dispatch|issue|completion|broadcast|retire) cycle=(\d+) token=(\d+) (.+)$', body, re.M)
            if len(events) != len(re.findall(r'^CPU09_B7_ADV_TRACE ', body, re.M)):
                raise ValueError('Malformed five-phase teaching trace')
            observed = run['observed']['traces'][key]
            if observed['events'] != len(events) or observed['sha256'] != fingerprint(events):
                raise ValueError('Teaching trace does not match independently parsed execution')
            lifetimes = {}
            for phase, cycle, token, payload in events:
                history = lifetimes.setdefault(int(token), [])
                if phase != PHASES[len(history)] or (history and int(cycle) < history[-1]['cycle']):
                    raise ValueError('Duplicate, missing or reordered lifetime phase')
                history.append({'phase': phase, 'cycle': int(cycle), 'payload': payload})
            complete = [token for token, history in lifetimes.items() if len(history) == len(PHASES)]
            if not complete or len(lifetimes) != observed['lifetimes']:
                raise ValueError('No complete surviving lifetime in teaching trace')
            token = complete[0]
            traces[f'entries={entries}/{key}'] = {
                'entries': entries, 'scenario': key, 'source_log': run['log'],
                'complete_trace': observed, 'sample_token': token,
                'sample_events': lifetimes[token],
            }
    expected = {f'entries={entries}/head=0:ns=0:relation={relation}:source=0:offers=2:retire=1:timing=2'
                for entries in (4, 8) for relation in range(3)}
    if set(traces) != expected:
        raise ValueError('Missing a geometry or age relation in archived traces')
    return {'schema_version': 1, 'cpu': 9, 'phases': list(PHASES), 'traces': traces}


def assessment(experiments, traces):
    lines = [
        '# CPU9 advancement assessment', '',
        'This assessment maps the unchanged `docs/assessment.md` criteria to executed, source-bound evidence. '
        'It does not assign a human oral-exam score or physical-design signoff. '
        '`qualification.json` carries the complete prerequisite and original-clause bindings.', '',
        '## Mechanism, cost and contract', '',
        'CPU9 removes CPU8\'s one-writer restriction by retaining successive architectural-name versions '
        'in the ROB. Each accepted instruction captures the youngest older producer\'s full lifetime '
        'identity or an already available value. The common bus wakes only the matching version. '
        'Retirement changes architectural state in program order; an older writer clears the map only '
        'when it is still that name\'s mapped owner. A redirect preserves its branch and every older '
        'instruction and rebuilds maps from the surviving prefix.', '',
        'The original CPU9 lesson, preserved in the publication baseline archive, explains the distinct '
        'x5 versions and their separate consumers. The current implementation contract and original '
        'backend review retain SystemVerilog ownership, independent architectural oracles and canonical '
        'build/lint provenance. Data-in-ROB storage, repeated value comparisons and a single result bus '
        'cost area and bandwidth; long true dependences, head-only serial service and finite ROB capacity '
        'still limit overlap. Those limits remain visible in the recorded counters.', '',
        'The original phrase "Force tag wraparound" is interpreted by the pre-existing supported contract: '
        'physical circular ROB slots wrap and are reused with distinct full 64-bit lifetime identities. '
        'The RTL asserts lifetime-token exhaustion instead of allowing token rollover. The earlier '
        'backlog3 products exercise zero/one/two intervening circular laps and legitimate stale replies. '
        'Neither those products nor graduation claim an executed 2^64-token wrap.', '',
        '| Assessment / mandatory advancement criterion | Validated evidence |',
        '| --- | --- |',
        '| Supported contract and readable implementation | Original G001, production CPU9 SystemVerilog, preserved lesson and source guide |',
        '| Inherited architecture/platform execution | Original G002: 56 canonical runs across seven tiers, including 32 positive UVM runs and two exact UVM negatives; pinned compiler/UVM/solver identities |',
        '| Mandatory scenario bins | All twelve unchanged V rows and G004 complete interaction bindings; all 57 ordinary native covergroup bins reached with intentional failures excluded |',
        '| Independent checker failure | Original G003 premature-map-clear and stale-value observers; actual slot-only matcher mutant; separate actual map-clear/lifetime formal mutants |',
        '| Reproduced failure and repair | Original G005 actual serial-head defect and identical repaired replay; actual-source formal negative traces and repaired implications |',
        '| Controlled benefit and resource limit | Original G006 five concurrent/serialized workload pairs with identical checked architectural retirement traces; eight-entry pressure reached |',
        '| Recovery and lifetime interactions | 1,728 four-entry and 3,456 eight-entry adversarial cells, distinct version values, three source slots, all head positions, three age relations, offered dispatch widths, older retirement and four result timings |',
        '| Formal safety and progress | G008 all 57 original obligations, reset/inductive properties, 16 reachable witnesses, actual source mutations, separate fair-service drain/ranking conditions |',
        '| External platform integration | G009 unchanged production RTL, cold two-hart OpenSBI/Linux execution with per-hart privilege/translation events and shared atomic result |',
        '| Reproducible teaching trace | Six raw five-phase traces, three age relations per geometry; exact extracted lifetime samples in `phase-traces.json` |', '',
        '## Same-edge recovery and surviving ownership', '',
        'The 5,184-cell supplement independently checks committed, older and younger values, source '
        'identities, ready bits, common-bus arbitration and the exact surviving prefix after every edge. '
        'Its legal age orders cover both producer/consumer surviving, consumer killed, or both killed. '
        'A killed producer with an older surviving consumer cannot arise because a consumer selects '
        'an older producer. Offered dispatches are rejected on the redirect edge; accepted dispatch '
        'and broadcast are observed before recovery when capacity permits. Losing responses remain '
        'held until accepted. After recovery all slots/names are reused before the selected legitimate '
        'late killed response returns. These are explicit supported-interface domains, not new exclusions.', '',
        '## Five independently observed phases', '',
        'The complete logs distinguish accepted dispatch, actual endpoint request acceptance, endpoint '
        'completion/presentation, common-bus acceptance, and ordered retirement. For each lifetime the '
        'parser requires unique ordered phases. Each of the six traces contains a complete surviving '
        'lifetime. Completion and broadcast may occur in the same cycle; they remain different events. '
        'The endpoint values in this backend supplement are prescribed opaque data; arithmetic/ISA '
        'correctness is supplied separately by the inherited suites.', '',
        '| Geometry | Age relation | Token | Dispatch | Issue | Completion | Broadcast | Retirement |',
        '| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |',
    ]
    for item in traces['traces'].values():
        relation = int(re.search(r'relation=(\d+)', item['scenario'])[1])
        values = [item['entries'], relation, item['sample_token'],
                  *[event['cycle'] for event in item['sample_events']]]
        lines.append('| ' + ' | '.join(map(str, values)) + ' |')
    lines += [
        '', '## Controlled measurements', '',
        'Each row pairs the same production core and workload: normal concurrent dispatch versus '
        'a control admitting one outstanding instruction. Exact retirement traces and final '
        'architectural state agree. Workloads 0–4 are the versions, pressure, FP versions, serial '
        'memory and compressed-stream fixtures. Cycles are measured simulation costs, not physical '
        'frequency, application IPC, or a measured comparison against a different CPU8 implementation.', '',
        '| Workload | Retirements per run | Concurrent cycles | Serial cycles | Concurrent maximum occupancy | Full cycles | Queue-full stalls |',
        '| ---: | ---: | ---: | ---: | ---: | ---: | ---: |',
    ]
    if len(experiments) != 10:
        raise ValueError('Incomplete controlled experiment inventory')
    for index, (normal, serial) in enumerate(zip(experiments[::2], experiments[1::2])):
        if ((normal['workload'], normal['baseline'], serial['workload'], serial['baseline']) != (index, 0, index, 1)
                or normal['events'] != serial['events'] or normal['trace'] != normal['events']
                or serial['trace'] != serial['events'] or serial['occupancy'] != 1):
            raise ValueError('Changed controlled experiment pair')
        values = [index, normal['events'], normal['cycles'], serial['cycles'],
                  normal['occupancy'], normal['full_cycles'], normal['stalls']]
        lines.append('| ' + ' | '.join(map(str, values)) + ' |')
    lines += [
        '', 'The pressure fixture reaches all eight ROB entries and records 387 full cycles and 316 '
        'queue-full stalls. Full cycles and stall counts are distinct observations and are not added '
        'together. The complete original event streams, commands, configurations and observers remain '
        'in `backlog4/core/results.json` and its compressed logs.', '',
        '## Reproduce the archive qualification', '',
        '```sh',
        'python3 tools/cpu09-backlog7-graduation.py check',
        'python3 tools/cpu09-backlog7-graduation.py self-test',
        'make graduation CPU=9',
        '```', '',
        'These commands require Python and the committed repository. They rederive the accepted '
        'archives and reject missing sources, changed commands, raw-log/coverage damage, incomplete '
        'prerequisites, shortened cell inventories, changed original clauses and missing trace phases. '
        'They do not rebuild simulators, rerun successful simulations or relaunch proof queries. '
        'The original replay commands and pinned tool identities remain in each prerequisite archive.', '',
        'Formal scope remains the reviewed two-entry backend with four names per namespace and six '
        'allocated lifetimes, full-width values/identities, both dispatch/retirement lanes and all five '
        'FU ports. Arbitrary service delays are permitted for safety; progress requires the explicit '
        'fair-service assumptions. Physical timing, CDC/RDC, PPA, silicon behavior and unrestricted '
        'ISA/geometry certification are outside this curriculum evidence.', '',
    ]
    return '\n'.join(lines)


def snapshot():
    # Each call checks archived bytes and observations. No solver, simulator,
    # earlier CPU publication, or completion/graduation command is invoked.
    previous = old.derive(9)
    if previous != read(PRIOR):
        raise ValueError('Original complete CPU9 finite/native archives changed')
    f = formal.check(quiet=True)
    b = boot.check(9, quiet=True)
    a = adversarial.check(quiet=True)
    proposals = {}
    for identity, result, kind, directory in (
            ('CPU09-G008', f, 'formal', formal.OUT),
            ('CPU09-G009', b, 'coverage', boot.location(9))):
        candidate = prerequisite_proposal(original_row(identity), result, kind, directory)
        if read(directory / 'proposed-rows.json') != [candidate]:
            raise ValueError('Changed complete formal/OS proposal: ' + identity)
        proposals[identity] = candidate
    rows = read(LEDGER)['requirements']
    validate_rows(rows, previous, proposals)
    traces = phase_traces(a)
    if read(OUT / 'phase-traces.json') != traces:
        raise ValueError('Extracted five-phase teaching traces changed')
    experiments = read(ROOT / 'cores/cpu09/verification/backlog4/core/results.json')['runs'][1]['observed']['experiments']
    if (OUT / 'assessment.md').read_text() != assessment(experiments, traces):
        raise ValueError('Assessment differs from validated traces or measurements')
    if hashlib.sha256(gzip.decompress(LESSON.read_bytes())).hexdigest() != LESSON_SHA256:
        raise ValueError('Original CPU9 teaching lesson changed')
    sources = {
        SELF, OUT / 'README.md', OUT / 'assessment.md', OUT / 'phase-traces.json',
        LESSON, PRIOR, ROOT / old.baseline_path(9), old.SELF, formal.SELF, boot.SELF,
        adversarial.SELF, ROOT / 'tools/coverage-audit.py',
        ROOT / 'docs/assessment.md', ROOT / 'docs/sources.md',
        ROOT / 'cores/cpu09/verification.md', ROOT / 'cores/cpu09/verification/contract.md',
        ROOT / 'cores/cpu09/verification/backend.md',
    }
    # Bind all raw archives used by the checked prerequisite chain, including
    # proof models/logs and native coverage databases, not just result banners.
    for directory in ('backlog', 'backlog2', 'backlog3', 'backlog4',
                      'backlog7/adversarial', 'backlog7/formal', 'backlog7/boot'):
        sources.update(path for path in (ROOT / 'cores/cpu09/verification' / directory).rglob('*')
                       if path.is_file() and '__pycache__' not in path.parts)
    for result in (previous, f, b, a):
        sources.update(ROOT / path for path in result['source_hashes'])
        sources.update(ROOT / path for path in result.get('artifact_hashes', {}))
    prerequisites, cells = {}, {}
    for row in rows:
        if row['id'] == IDENTITY:
            continue
        audit.validate_checked(row, 9)
        paths = sorted({entry['path'] for entry in row['evidence']}
                       | {entry['path'] for entry in row.get('interaction_evidence', [])})
        sources.update(ROOT / path for path in paths)
        measured = sum(len(entry['required_cells']) for entry in row.get('interaction_evidence', []))
        prerequisites[row['id']] = {
            'row_fingerprint': fingerprint(row), 'evidence': paths,
            'measured_cells': measured, 'documentary': bool(row.get('documentary')),
        }
        cells['prerequisite/' + row['id']] = max(1, measured)
    if len(prerequisites) != 20 or sum('-V' in key for key in prerequisites) != 12:
        raise ValueError('Missing original graduation prerequisite')
    native = {key.split('/native-bin/', 1)[1]: count for key, count in previous['cells'].items()
              if key.startswith('CPU09-G002/native-bin/')}
    if len(native) != 57 or previous['ordinary_native_bins'] != 57 or any(count <= 0 for count in native.values()):
        raise ValueError('Missing ordinary native scenario bin')
    cells.update({'native-bin/' + name: count for name, count in native.items()})
    for label, result in (('formal', f), ('linux', b), ('adversarial', a)):
        cells.update({label + '/' + name: count for name, count in result['cells'].items()})
    for key, trace in traces['traces'].items():
        cells['trace/' + key] = trace['complete_trace']['events']
    for key, count in previous['cells'].items():
        if key.startswith('CPU09-G006/'):
            cells['performance/' + key.removeprefix('CPU09-G006/')] = count
    controls = read(ROOT / 'cores/cpu09/verification/backlog/results.json')
    for name in ('map-clear-unit-checker-negative:CPU09_MAP_CLEAR',
                 'stale-value-unit-checker-negative:CPU09_STALE_VALUE',
                 'missing_lifetime_comparison:actual_rtl_mutation'):
        if controls['cells'].get(name, 0) <= 0:
            raise ValueError('Required original checker failure is absent')
        cells['checker/' + name] = controls['cells'][name]
    return {
        'schema_version': 1, 'cpu': 9, 'status': 'pass', 'baseline_commit': BASE,
        'requirements_closed': [IDENTITY], 'scope': SCOPE,
        'original_contracts': {row['id']: {key: row[key] for key in ('id', 'title', 'required_interactions')}
                               for row in rows},
        'retained_prior_rows': 18, 'prerequisites': prerequisites,
        'ordinary_native_bins': native,
        'phase_trace_summary': {key: value['complete_trace'] for key, value in traces['traces'].items()},
        'controlled_experiments': experiments,
        'obligation_mapping': obligation_mapping(cells),
        'cells': dict(sorted(cells.items())), 'defined': len(cells), 'unhit': [],
        'source_hashes': {rel(path): sha(path) for path in sorted(sources)},
    }


def proposed(result):
    row = copy.deepcopy(original_row(IDENTITY))
    path, cells = rel(OUT / 'qualification.json'), sorted(result['cells'])
    row.update(status='checked', open=[], inapplicability_reason=None,
               evidence=[{'kind': 'coverage', 'path': path, 'detail': result['scope']},
                         {'kind': 'source', 'path': rel(OUT / 'assessment.md'),
                          'detail': 'Unchanged assessment criteria, exact observed five-phase traces, controlled equal-architecture measurements and explicit limits.'}],
               interaction_evidence=[{'interaction': text, 'path': path,
                                      'required_cells': cells, 'hit_cells': cells}
                                     for text in row['required_interactions']])
    row.pop('documentary', None)
    return row


def validate_record(value, expected):
    if value != expected:
        raise ValueError('Changed or incomplete original CPU9 graduation evidence')


def check(data=None, quiet=False):
    value = read(OUT / 'qualification.json') if data is None else data
    validate_record(value, snapshot())
    proposal = proposed(value)
    if read(OUT / 'proposed-rows.json') != [proposal]:
        raise ValueError('Changed canonical complete graduation proposal')
    row = next(item for item in read(LEDGER)['requirements'] if item['id'] == IDENTITY)
    if row != proposal:
        raise ValueError('Complete original-contract G007 qualification is not registered')
    audit.validate_checked(row, 9)
    if not quiet:
        print('PASS CPU09-G007: all 21 original requirements; 18 earlier rows unchanged; '
              '57/57 native bins; 5184 simultaneous recovery products; six five-phase traces; '
              'ten original clauses; complete reduced formal and actual two-hart OS evidence', flush=True)
    return value


def record():
    OUT.mkdir(parents=True, exist_ok=True)
    a = adversarial.check(quiet=True)
    traces = phase_traces(a)
    experiments = read(ROOT / 'cores/cpu09/verification/backlog4/core/results.json')['runs'][1]['observed']['experiments']
    write(OUT / 'phase-traces.json', traces)
    (OUT / 'assessment.md').write_text(assessment(experiments, traces))
    result = snapshot()
    write(OUT / 'qualification.json', result)
    proposal = proposed(result)
    audit.validate_checked(proposal, 9)
    write(OUT / 'proposed-rows.json', [proposal])
    print('PASS CPU09-G007 complete original-contract proposal; registration remains a separate publication step', flush=True)


def self_test():
    # One complete rederivation per self-test. Damaged candidates are then
    # compared to that independently rederived record, rather than rerunning
    # successful inherited campaigns for each negative case.
    expected = snapshot()
    value = read(OUT / 'qualification.json')
    validate_record(value, expected)
    previous = read(PRIOR)
    proposals = {identity: read(directory / 'proposed-rows.json')[0]
                 for identity, directory in (('CPU09-G008', formal.OUT),
                                             ('CPU09-G009', boot.location(9)))}
    rows = read(LEDGER)['requirements']
    validate_rows(rows, previous, proposals)
    if next(row for row in rows if row['id'] == IDENTITY) != proposed(value):
        raise ValueError('Self-test requires the complete registered graduation')
    rejected = 0

    def reject(callback):
        nonlocal rejected
        try:
            callback()
        except (ValueError, KeyError, TypeError, IndexError):
            rejected += 1
        else:
            raise ValueError('Damaged CPU9 graduation evidence was accepted')

    for key, item in (
            ('status', 'open'), ('requirements_closed', []), ('scope', 'unrestricted ISA correctness'),
            ('baseline_commit', 'wrong'), ('original_contracts', {}), ('retained_prior_rows', 17),
            ('source_hashes', {}), ('prerequisites', {}), ('ordinary_native_bins', {}),
            ('phase_trace_summary', {}), ('controlled_experiments', []),
            ('obligation_mapping', {}), ('cells', {}), ('defined', 0), ('unhit', ['missing'])):
        damaged = copy.deepcopy(value)
        damaged[key] = item
        reject(lambda: validate_record(damaged, expected))
    damaged = copy.deepcopy(value)
    name = next(iter(damaged['source_hashes']))
    damaged['source_hashes'][name] = '0' * 64
    reject(lambda: validate_record(damaged, expected))
    for field, item in (('title', 'weakened'), ('required_interactions', []),
                        ('evidence', []), ('status', 'not_applicable')):
        damaged = copy.deepcopy(rows)
        damaged[0][field] = item
        reject(lambda: validate_rows(damaged, previous, proposals))
    reject(lambda: validate_rows(rows[:-1], previous, proposals))
    reject(lambda: validate_rows(rows + [rows[0]], previous, proposals))
    for identity in ('CPU09-G008', 'CPU09-G009'):
        damaged = copy.deepcopy(rows)
        row = next(row for row in damaged if row['id'] == identity)
        row['interaction_evidence'][0]['required_cells'] = []
        row['interaction_evidence'][0]['hit_cells'] = []
        reject(lambda: validate_rows(damaged, previous, proposals))
    for identity, kind, directory in (('CPU09-G008', 'formal', formal.OUT),
                                       ('CPU09-G009', 'coverage', boot.location(9))):
        damaged = read(directory / 'results.json')
        damaged['scope'] = 'Unsupported unrestricted correctness claim'
        reject(lambda: prerequisite_proposal(original_row(identity), damaged, kind, directory))
    for field, item in (('required_interactions', ['partial graduation']), ('documentary', True),
                        ('status', 'not_applicable')):
        damaged = copy.deepcopy(rows)
        next(row for row in damaged if row['id'] == IDENTITY)[field] = item
        reject(lambda: validate_rows(damaged, previous, proposals))
    for missing in ('formal/consequence/conditional-map-clear', 'formal/actual-rtl-negative/bad-lifetime',
                    'checker/map-clear-unit-checker-negative:CPU09_MAP_CLEAR'):
        damaged = dict(value['cells'])
        del damaged[missing]
        reject(lambda: obligation_mapping(damaged))
    for prefix in ('adversarial/', 'native-bin/', 'trace/', 'performance/'):
        damaged = {key: count for key, count in value['cells'].items() if not key.startswith(prefix)}
        reject(lambda: obligation_mapping(damaged))
    damaged = copy.deepcopy(value)
    first = next(iter(damaged['ordinary_native_bins']))
    damaged['ordinary_native_bins'][first] = 0
    reject(lambda: validate_record(damaged, expected))
    damaged = copy.deepcopy(value)
    removed = next(key for key in damaged['cells'] if key.startswith('trace/'))
    damaged['cells'].pop(removed)
    damaged['defined'] -= 1
    damaged['obligation_mapping']['separate-five-phases']['required_cells'].remove(removed)
    reject(lambda: validate_record(damaged, expected))
    print('PASS CPU9 graduation damaged-record/contract/inventory controls=' + str(rejected), flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['run', 'record', 'check', 'self-test'])
    args = parser.parse_args()
    {'run': record, 'record': record, 'check': check, 'self-test': self_test}[args.action]()
