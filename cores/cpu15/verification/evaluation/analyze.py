#!/usr/bin/env python3
"""Produce comparison tables from the accepted measurements, without simulating a CPU."""
from __future__ import annotations
from collections import defaultdict
import hashlib
import json
from pathlib import Path

BASE=Path(__file__).resolve().parent

def main():
    source=BASE/'measurements.json'
    content=source.read_bytes();rows=json.loads(content)['rows']
    manifest=json.loads((BASE/'sources.json').read_text())
    groups=defaultdict(list)
    for row in rows:groups[(row['configuration'],row['workload'],row['variant'])].append(row)
    expected={(name,w,v) for name in manifest['configurations'] for w in range(4) for v in range(4)}
    assert set(groups)==expected
    assert all({row['seed'] for row in values}==set(manifest['seeds']) for values in groups.values())
    def average(name,w,v,key):
        values=groups[(name,w,v)];return sum(row[key] for row in values)/len(values)
    text=['# CPU15 finite parameter comparison','',
          'Derived from accepted `measurements.json` with SHA-256 `'+hashlib.sha256(content).hexdigest()+'`. '
          'This report averages the two published seeds. The exact per-seed values and architectural traces remain in the accepted campaign.',
          '', 'Ratios below are measured cycles divided by the baseline-mechanism cycles at the same parameter point. '
          'A ratio below 1 means fewer cycles on that specific synthetic program. These four programs are controls and mechanism exercises, not an application benchmark suite.']
    for w,name in enumerate(manifest['workloads']):
        text+=['','## '+name.replace('_',' ').capitalize(),'',
          '| Actual parameter point | Baseline cycles | VP cycles / ratio | Runahead cycles / ratio | Both cycles / ratio |',
          '|---|---:|---:|---:|---:|']
        for point in manifest['configurations']:
            base=average(point,w,0,'cycles')
            columns=['| '+point+' | '+f'{base:.1f}']
            for variant in (1,2,3):
                cycles=average(point,w,variant,'cycles');columns.append(f'{cycles:.1f} / {cycles/base:.3f}')
            text.append(' | '.join(columns)+' |')
    text+=['','## Prediction observations at the default parameter point','',
       'Coverage here means prediction admissions per architectural load record. It is not normalized to the smaller set of cycles in which the microarchitecture offered an eligible prediction candidate. Accuracy is correct actual validations divided by all actual validations. All admitted predictions in these executions receive a real validation. Lead cycles are summed over predictions within a run, then averaged across seeds; they are not the mean lead per prediction. A dash means the denominator is zero.','',
       '| Program | Mechanisms | Admissions per 100 loads | Accuracy | Correct / wrong predictions | Replays | Sum of correct first-use lead cycles |',
       '|---|---|---:|---:|---:|---:|---:|']
    for w,name in enumerate(manifest['workloads']):
        for v,variant in enumerate(manifest['variants']):
            metric=lambda key:average('baseline',w,v,key)
            coverage=f"{100*metric('predictions')/metric('loads'):.1f}" if metric('loads') else '-'
            accuracy=f"{100*metric('matched_values')/metric('predictions'):.1f}%" if metric('predictions') else '-'
            text.append('| '+name+' | '+variant+' | '+coverage+' | '+accuracy+' | '+
                f"{metric('matched_values'):.1f} / {metric('mismatches'):.1f} | {metric('replays'):.1f} | {metric('correct_lead_cycles'):.1f} |")
    text+=['','## Memory and activity observations at the default parameter point','',
       '| Program | Mechanisms | Useful / late / useless fills | Physical reads | Interface bit transitions |',
       '|---|---|---:|---:|---:|']
    for w,name in enumerate(manifest['workloads']):
        for v,variant in enumerate(manifest['variants']):
            metric=lambda key:average('baseline',w,v,key)
            text.append('| '+name+' | '+variant+' | '+
                f"{metric('useful_fills'):.1f} / {metric('late_fills'):.1f} / {metric('useless_fills'):.1f} | "+
                f"{metric('physical_reads'):.1f} | {metric('interface_toggles'):.1f} |")
    text+=['','## Event-category limits','',
       'Across the complete 224-cell product, the observed totals are listed below. A zero is an observed absence, not evidence that a forced instance of that event was exercised. In particular, this campaign does not qualify nonzero late-fill, eviction, pollution or fill-rejection scenarios.','',
       '| Event | Observed total | Cells with a nonzero count |',
       '|---|---:|---:|']
    for key in ('accepted_fills','useful_fills','late_fills','useless_fills','fill_evictions','pollution_misses','rejected_fills'):
        text.append('| '+key+' | '+str(sum(row[key] for row in rows))+' | '+str(sum(row[key]>0 for row in rows))+' |')
    text+=['','## How to interpret the comparison','',
       'The root-word memory service is deliberately long, and architectural stores force its cache word to be revisited. '
       'Value accuracy, usable operand lead and cycle reduction are separate measurements. '
       'A correct prediction can still cost cycles if its lookup, replay or ordering machinery does not shorten the critical path.',
       '', 'Runahead usefulness depends on independent addresses and retained cache residency. '
       'The pointer workload requires the missing value before it can form the next address; a correctly poisoned runahead engine may discover no useful data reads there. '
       'Independent and streaming accesses offer a different opportunity. The extra instruction-fetch traffic remains part of the measured physical reads.',
       '', 'A table or budget sweep that leaves a particular result unchanged is a measured zero effect for this program and provider. '
       'It is not a general statement that the parameter never matters. The low pseudo budget is deliberately eight, which can terminate the longer explorer bodies before their natural end.',
       '', 'Read `README.md` and `RESULTS.md` for the exact accepted-fill classification, replacement-only pollution proxy, '
       'retired-load residence definition and interface-activity boundary. Physical bit transitions are not joules or watts. '
       'No claim is made about silicon frequency, area, Linux performance, unrestricted memory-service guarantees or full CPU15 graduation.', '']
    (BASE/'ANALYSIS.md').write_text('\n'.join(text))
    print('CPU15_EVAL_ANALYSIS_PASS cells='+str(len(rows)))

if __name__=='__main__':main()
