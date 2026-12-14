#!/usr/bin/env python3
"""Execute and revalidate CPU9's simultaneous dispatch/result/recovery matrix."""
from __future__ import annotations

import argparse
import copy
import importlib.util
import itertools
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SELF = Path(__file__).resolve()
OUT = ROOT / 'cores/cpu09/verification/backlog7/adversarial'
BENCH = OUT / 'adversarial_trace.sv'
CASES = OUT / 'adversarial_cases.svh'
SCAFFOLD = ROOT / 'cores/cpu09/verification/backlog4/backend_shared.svh'
TOP = 'cpu09_backlog7_adversarial'
INCLUDE = 'cores/cpu09/verification/backlog7/adversarial'
spec = importlib.util.spec_from_file_location('cpu09_adversarial_support', ROOT / 'tools/cpu07-10-backlog4-support.py')
s = importlib.util.module_from_spec(spec)
spec.loader.exec_module(s)
SCOPE = ('Executed actual CPU9 backend with four and default eight entries. Every physical head crosses integer/FP producer names, three producer/consumer/branch age relations, all three source slots, zero/one/two offered dispatches, older same-name retirement disabled/enabled, and four producer-broadcast timings around recovery. The matrix independently checks distinct committed/older/younger values, accepted source versions and ready operands, actual redirect-edge result arbitration and dispatch suppression, surviving older maps and requests, and exact ordered architectural effects. Before each cell the queue wraps; after recovery all slots and names are reused, with a legitimate delayed killed result in the deferred case. Five-phase traces and two exclusive checker-negative runs are archived. Synthetic execution responses isolate backend ownership and do not certify arithmetic or physical throughput.')


def generated():
    text = SCAFFOLD.read_text().split('  task automatic serial_matrix;', 1)[0]
    replacements = [
        ('module `BACKLOG_MODULE;', 'module ' + TOP + ' #(parameter int ENTRIES=4);'),
        ('localparam int CPU=`BACKLOG_CPU, ENTRIES=8, REGS=36;', 'localparam int CPU=9, REGS=36;'),
        ('`BACKLOG_BACKEND', 'cpu09_backend'),
        ('B4_', 'B7_ADV_'),
        ('BACKLOG4', 'B7_ADV'),
    ]
    for old, new in replacements:
        if old not in text:
            raise ValueError('Independent observer generation anchor changed: ' + old)
        text = text.replace(old, new)
    anchors = [
        ('  bit mutation_used=0;', '  bit mutation_used=0;\n  bit trace_enabled=0;'),
        ('      ledger[token].alive=0;ledger[token].retired=1;token=active.pop_front();',
         '      if(trace_enabled)$display("CPU09_B7_ADV_TRACE phase=retire cycle=%0d token=%0d pc=%h value=%h",cycles,token,rec.uop.pc,rec.value);\n      ledger[token].alive=0;ledger[token].retired=1;token=active.pop_front();'),
        ('    require(int\'(dbg.occupancy)==active.size(),"B7_ADV_OCCUPANCY","accepted minus retired/killed population");',
         '    require(int\'(dbg.occupancy)==active.size(),"B7_ADV_OCCUPANCY","accepted minus retired/killed population");\n    foreach(active[i])captured_check(active[i]);'),
        ('        rr_model=(winner+1)%FU_COUNT;token=rq[winner].token;',
         '        rr_model=(winner+1)%FU_COUNT;token=rq[winner].token;\n        if(trace_enabled)$display("CPU09_B7_ADV_TRACE phase=broadcast cycle=%0d token=%0d port=%0d live=%0d value=%h",cycles,token,winner,ledger.exists(token)&&ledger[token].alive,rq[winner].value);'),
        ('          ledger[token].issued=1;ledger[token].port_id=p;issues++;',
         '          ledger[token].issued=1;ledger[token].port_id=p;issues++;\n          if(trace_enabled)$display("CPU09_B7_ADV_TRACE phase=issue cycle=%0d token=%0d port=%0d source=%h operand=%h",cycles,token,p,observed.source_token,observed.operand);'),
        ('          ledger[token]=rec;active.push_back(token);allocations++;',
         '          ledger[token]=rec;active.push_back(token);allocations++;\n          if(trace_enabled)$display("CPU09_B7_ADV_TRACE phase=dispatch cycle=%0d token=%0d pc=%h source=%h value=%h",cycles,token,rec.uop.pc,rec.sources,rec.value);'),
        ('    rq[p]=\'0;rq[p].valid=1;rq[p].token=token;rq[p].value=ledger[token].value;',
         '    rq[p]=\'0;rq[p].valid=1;rq[p].token=token;rq[p].value=ledger[token].value;\n    if(trace_enabled)$display("CPU09_B7_ADV_TRACE phase=completion cycle=%0d token=%0d port=%0d value=%h",cycles,token,p,ledger[token].value);'),
    ]
    for anchor, replacement in anchors:
        if text.count(anchor) != 1:
            raise ValueError('Observer/trace anchor changed: ' + anchor)
        text = text.replace(anchor, replacement)
    return ('`timescale 1ns/1ps\n`define CPU09_B3\n'
            '// Exact independent ledger derivative; see cpu09-backlog7-adversarial.py.\n'
            + text + '\n`include "adversarial_cases.svh"\n')


def sources():
    return ['cores/cpu09/rtl/cpu05_pkg.sv', 'cores/cpu09/rtl/cpu08_pkg.sv',
            'cores/cpu09/rtl/cpu09_backend.sv', s.rel(BENCH)]


def snapshot():
    return s.snapshot(sources() + [s.rel(SELF), s.rel(CASES), s.rel(SCAFFOLD),
                                  'tools/cpu07-10-backlog4-support.py', s.rel(OUT / 'README.md')])


def expected(entries):
    return {f'head={h}:ns={ns}:relation={rel}:source={src}:offers={offers}:retire={retire}:timing={timing}'
            for h, ns, rel, src, offers, retire, timing in
            itertools.product(range(entries), range(2), range(3), range(3), range(3), range(2), range(4))}


def parse(text, code, entries):
    s.positive(text, code)
    pattern = r'^CPU09_B7_ADV_CELL id=recovery key=(\S+) checks=(\d+) cycles=(\d+) allocations=(\d+) issues=(\d+) completions=(\d+) retirements=(\d+)$'
    rows = re.findall(pattern, text, re.M)
    keys = [key for key, *_ in rows]
    if len(keys) != len(set(keys)) or set(keys) != expected(entries):
        raise ValueError('Missing/duplicate/foreign simultaneous CPU9 recovery cell')
    if len(re.findall(r'^CPU09_B7_ADV_CELL ', text, re.M)) != len(keys):
        raise ValueError('Malformed adversarial cell marker')
    previous = [0] * 6
    for key, *counts in rows:
        current = list(map(int, counts))
        if any(n <= p for n, p in zip(current, previous)):
            raise ValueError('Cell did not advance all independent execution checks')
        previous = current
    summaries = re.findall(r'^CPU09_B7_ADV_PASS (.+)$', text, re.M)
    if len(summaries) != 1:
        raise ValueError('Missing unique adversarial completion')
    summary = {k: int(v) for k, v in re.findall(r'(\w+)=(\d+)', summaries[0])}
    fields = {'entries', 'cells', 'checks', 'cycles', 'allocations', 'issues', 'completions',
              'retirements', 'redirects', 'stale', 'accepted_concurrent', 'rejected_redirect', 'distinct_versions'}
    if set(summary) != fields or summary['entries'] != entries or summary['cells'] != len(keys) or any(summary[k] <= 0 for k in summary):
        raise ValueError('Wrong/nonvacuous adversarial summary')
    if [summary[k] for k in ['cycles', 'allocations', 'issues', 'completions', 'retirements']] != previous[1:] or summary['checks'] <= previous[0]:
        raise ValueError('Final summary is not the observed execution')
    # Traces are intentionally small. There is one complete five-phase trace
    # for each age relation, with actual accepted dispatch/broadcast before the
    # recovery and a simultaneous older-version retirement on the first edge.
    parts = re.split(r'^CPU09_B7_ADV_TRACE_BEGIN key=(\S+)\n', text, flags=re.M)
    traces = {}
    if len(parts) != 7:
        raise ValueError('Three independently selected phase traces are required')
    for index in range(1, len(parts), 2):
        key, body = parts[index:index + 2]
        body = body.split('CPU09_B7_ADV_TRACE_END', 1)[0]
        if key not in expected(entries) or key in traces:
            raise ValueError('Wrong or duplicate phase-trace scenario')
        events = re.findall(r'^CPU09_B7_ADV_TRACE phase=(dispatch|issue|completion|broadcast|retire) cycle=(\d+) token=(\d+) (.+)$', body, re.M)
        if len(events) != len(re.findall(r'^CPU09_B7_ADV_TRACE ', body, re.M)):
            raise ValueError('Malformed phase trace')
        phases = {phase for phase, *_ in events}
        if phases != {'dispatch', 'issue', 'completion', 'broadcast', 'retire'}:
            raise ValueError('A mechanism phase is absent')
        history = {}
        for phase, cyc, tok, payload in events:
            cycle, token = int(cyc), int(tok)
            stages = history.setdefault(token, {})
            if phase in stages:
                raise ValueError('Duplicate lifetime phase')
            predecessor = {'issue': 'dispatch', 'completion': 'issue', 'broadcast': 'completion', 'retire': 'broadcast'}.get(phase)
            if predecessor and (predecessor not in stages or cycle < stages[predecessor]):
                raise ValueError('Phase ordering/identity is not retained')
            stages[phase] = cycle
        if not any(len(stages) == 5 for stages in history.values()):
            raise ValueError('Trace lacks a complete surviving lifetime')
        traces[key] = {'events': len(events), 'lifetimes': len(history), 'sha256': s.fingerprint(events)}
    return {'cells': len(keys), 'inventory_sha256': s.fingerprint(sorted(keys)), 'summary': summary, 'traces': traces}


def negative(text, code, diagnostic):
    s.negative(text, code, diagnostic)
    if re.search(r'CPU09_B7_ADV_(?:CELL|PASS)', text):
        raise ValueError('Negative execution contributes positive coverage')


def parameters(entries):
    return ['-Wno-WIDTH', f'-GENTRIES={entries}']


def measured_cells(records):
    return {f'entries={entries}/simultaneous-recovery': records[str(entries)]['cells'] for entries in [4, 8]}


def check(data=None, quiet=False):
    d = json.loads((OUT / 'results.json').read_text()) if data is None else data
    if BENCH.read_text() != generated():
        raise ValueError('Independent observer derivative changed')
    if d['cpu'] != 9 or d['status'] != 'pass' or d['scope'] != SCOPE or d['source_hashes'] != snapshot() or set(d['builds']) != {'4', '8'} or len(d['runs']) != 4:
        raise ValueError('Wrong CPU9 adversarial scope/inventory')
    observations = {}
    for entries in [4, 8]:
        b = d['builds'][str(entries)]
        if b['cpu'] != 9 or b['name'] != f'backlog7-adversarial-{entries}' or b['sources'] != sources() or b['top'] != TOP or b['include'] != INCLUDE or b['parameters'] != parameters(entries):
            raise ValueError('Wrong actual RTL build/configuration')
        s.check_build(b, snapshot())
        r = d['runs'][0 if entries == 4 else 1]
        text = s.check_run(r, b, [])
        observations[str(entries)] = parse(text, r['exit_code'], entries)
        if r['name'] != f'positive-{entries}' or r['observed'] != observations[str(entries)]:
            raise ValueError('Changed actual adversarial observation')
    for index, mutation, diagnostic in [(2, 'readiness', 'B7_ADV_CAPTURE'), (3, 'survivor', 'B7_ADV_SURVIVOR')]:
        r = d['runs'][index]
        text = s.check_run(r, d['builds']['4'], [f'+MUTATE={mutation}'])
        negative(text, r['exit_code'], diagnostic)
        if r['name'] != f'negative-{mutation}' or r['expected_fatal'] != diagnostic or 'observed' in r:
            raise ValueError('Wrong exact checker-negative binding')
    cells = measured_cells(observations)
    if d['cells'] != cells or d['defined'] != len(cells) or d['unhit'] != []:
        raise ValueError('Missing measured adversarial groups')
    if not quiet:
        print('PASS CPU9 G007 adversarial:5184 simultaneous recovery products,6 five-phase traces,2 exact checker negatives')
    return d


def run(args):
    OUT.mkdir(parents=True, exist_ok=True)
    BENCH.write_text(generated())
    before = snapshot()
    builds, runs, observations = {}, [], {}
    for entries in [4, 8]:
        b = s.build(9, f'backlog7-adversarial-{entries}', sources(), TOP, INCLUDE,
                    args.verilator, args.jobs, before, OUT, parameters(entries))
        builds[str(entries)] = b
        r, text = s.run_one(b, [], OUT, f'positive-{entries}')
        r['observed'] = parse(text, r['exit_code'], entries)
        observations[str(entries)] = r['observed']
        runs.append(r)
    for mutation, diagnostic in [('readiness', 'B7_ADV_CAPTURE'), ('survivor', 'B7_ADV_SURVIVOR')]:
        r, text = s.run_one(builds['4'], [f'+MUTATE={mutation}'], OUT, f'negative-{mutation}')
        negative(text, r['exit_code'], diagnostic)
        r['expected_fatal'] = diagnostic
        runs.append(r)
    if snapshot() != before:
        raise ValueError('Sources changed during actual adversarial execution')
    cells = measured_cells(observations)
    s.write(OUT / 'results.json', {'schema_version': 1, 'cpu': 9, 'status': 'pass',
                                 'source_hashes': before, 'builds': builds, 'runs': runs,
                                 'cells': cells, 'defined': len(cells), 'unhit': [], 'scope': SCOPE})
    check()


def self_test():
    d = check(quiet=True)
    rejected = 0

    def reject(fn):
        nonlocal rejected
        try:
            fn()
        except (ValueError, KeyError, TypeError):
            rejected += 1
        else:
            raise ValueError('Damaged adversarial evidence accepted')

    for key, value in [('status', 'open'), ('scope', 'different'), ('source_hashes', {}),
                       ('cells', {}), ('defined', 0), ('unhit', ['missing'])]:
        bad = copy.deepcopy(d)
        bad[key] = value
        reject(lambda: check(bad, quiet=True))
    bad = copy.deepcopy(d)
    bad['builds']['4']['parameters'] = ['-GENTRIES=2']
    reject(lambda: check(bad, quiet=True))
    bad = copy.deepcopy(d)
    bad['runs'][0]['command'] = ['foreign']
    reject(lambda: check(bad, quiet=True))
    bad = copy.deepcopy(d)
    bad['runs'][0]['observed'] = {}
    reject(lambda: check(bad, quiet=True))
    text = s.raw(d['runs'][0]['log'])
    line = next(v for v in text.splitlines() if v.startswith('CPU09_B7_ADV_CELL '))
    reject(lambda: parse(text.replace(line + '\n', '', 1), 0, 4))
    reject(lambda: parse(text + '\n' + line + '\n', 0, 4))
    reject(lambda: parse(text + '\n%Error: hidden failure\n', 0, 4))
    phase = next(v for v in text.splitlines() if v.startswith('CPU09_B7_ADV_TRACE phase=issue '))
    reject(lambda: parse(text.replace(phase + '\n', '', 1), 0, 4))
    for record in d['runs'][2:]:
        raw = s.raw(record['log'])
        reject(lambda: negative(raw.replace(record['expected_fatal'], 'WRONG_CHECKER'), record['exit_code'], record['expected_fatal']))
        reject(lambda: negative(raw + '\nCPU09_B7_ADV_PASS forged\n', record['exit_code'], record['expected_fatal']))
    print('PASS CPU9 adversarial damaged-record controls=' + str(rejected))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['run', 'check', 'self-test'])
    parser.add_argument('--jobs', type=int, default=1)
    parser.add_argument('--verilator', default=str(ROOT / '.tools/python/verilator/bin/verilator'))
    args = parser.parse_args()
    if args.action == 'run':
        run(args)
    elif args.action == 'check':
        check()
    else:
        self_test()
