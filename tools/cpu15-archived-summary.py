#!/usr/bin/env python3
"""Report accepted CPU15 four-way measurements without rerunning simulations."""
import hashlib
import json
import re
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

def sha(data):
    return hashlib.sha256(data).hexdigest()

def require(value, message):
    if not value:
        raise ValueError(message)

def collect():
    path = ROOT / 'cores/cpu15/verification/wave3/evidence.json'
    certificate = json.loads(path.read_text())
    require(certificate['status'] == 'pass', 'Unaccepted archived campaign')
    for name, expected in certificate['source_hashes'].items():
        require(sha((ROOT / name).read_bytes()) == expected, 'Changed archived input: ' + name)
    archive = ROOT / certificate['archive']['path']
    require(sha(archive.read_bytes()) == certificate['archive']['sha256'], 'Changed archived evidence ZIP')
    rows = []
    with zipfile.ZipFile(archive) as source:
        require(len(source.namelist()) == len(set(source.namelist())), 'Duplicate archive members')
        for width in (4, 6):
            for seed in (1, 42):
                name = f'build/cpu15-wave3/logs/core-{width}-seed-{seed}.log'
                data = source.read(name)
                bound = certificate['artifacts'][name]
                expected = bound['sha256'] if isinstance(bound, dict) else bound
                require(sha(data) == expected, 'Unbound archived run log: ' + name)
                lines = data.decode().splitlines()
                require(lines[0] == f'CPU15_W3_BEGIN seed={seed} width={width}', 'Wrong execution envelope')
                require(sum(line.startswith('CPU15_W3_PASS ') for line in lines) == 1, 'Missing unique archived PASS')
                parsed = []
                for line in lines:
                    if not line.startswith('CPU15_W3_CASE '):
                        continue
                    fields = dict((key, int(value)) for key, value in re.findall(r'(\w+)=(\d+)', line))
                    if fields['case'] < 4:
                        parsed.append(fields)
                require([r['case'] for r in parsed] == [0, 1, 2, 3], 'Incomplete archived ablation inventory')
                require(all(r['records'] == 61 and r['stores'] == 11 for r in parsed), 'Inconsistent architectural workload')
                baseline = parsed[0]
                for row in parsed:
                    rows.append(dict(width=width, seed=seed, mode=('baseline', 'value', 'runahead', 'both')[row['case']],
                        **row, cycle_change_pct=round(100 * (row['cycles'] / baseline['cycles'] - 1), 4),
                        speedup=round(baseline['cycles'] / row['cycles'], 6),
                        physical_read_change_pct=round(100 * (row['physical_reads'] / baseline['physical_reads'] - 1), 4),
                        source_log=name, source_log_sha256=sha(data)))
    return dict(schema_version=1, cpu=15, evidence_kind='reused_archived_executions',
        source_certificate=str(path.relative_to(ROOT)), certificate_sha256=sha(path.read_bytes()),
        archive_sha256=certificate['archive']['sha256'], new_simulations=0, rows=rows)

if __name__ == '__main__':
    result = collect()
    output = ROOT / 'cores/cpu15/verification/closure/archived-measurements.json'
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(json.dumps(result, indent=2, sort_keys=True) + '\n')
    lines = ['# CPU15 archived mechanism comparison', '',
        'These are measurements from the previously accepted wave-three archive. The report checks the exact current source hashes, certificate, archive, and raw log bytes; it performs **zero new simulations**.', '',
        'Each ablation uses the same 61 retired architectural records and 11 coherent stores. The synthetic provider holds the trigger for approximately 2,000 cycles. This finite stress program is a correctness workload, not a representative application benchmark. Lower cycle counts are better.', '',
        '| Width | Seed | Mechanisms | Cycles | Change from baseline | Physical reads | Pseudo-instructions |',
        '| ---: | ---: | --- | ---: | ---: | ---: | ---: |']
    for r in result['rows']:
        lines.append(f"| {r['width']} | {r['seed']} | {r['mode']} | {r['cycles']:,} | {r['cycle_change_pct']:+.2f}% | {r['physical_reads']} | {r['pseudo']} |")
    lines.extend(['',
        'The tested mechanisms increase execution time on this program. In particular, a deliberately wrong value prediction must replay, and runahead executes extra instructions and memory requests. These archived measurements must not be presented as a speedup.', '',
        'The old test compares each enabled architectural trace with the disabled trace and a separate RV64 interpreter. Counts for accepted cache fills are available in the archive, but it did not measure useful/late/useless classification, cache pollution, toggle activity, energy, area, or clock frequency. Those quantities remain unmeasured; an accepted fill is not automatically a useful fill.', '',
        'New policy-core tests have separate evidence. Reusing this archive preserves the measurement for its exact old RTL; it does not silently relabel it as a performance measurement of a changed core.', '',
        'Reproduce this report without rerunning RTL:', '',
        '```sh', 'python3 tools/cpu15-archived-summary.py', '```', '',
        'Source: `cores/cpu15/verification/wave3/evidence.json` and `evidence-run.zip`.'])
    (ROOT / 'docs/cpu15-archived-measurements.md').write_text('\n'.join(lines) + '\n')
    print('CPU15_ARCHIVED_MEASUREMENTS_PASS rows=16 new_simulations=0')
