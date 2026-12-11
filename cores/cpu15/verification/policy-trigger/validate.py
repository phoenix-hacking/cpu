"""Check exact matrix outcomes and native coverage, not merely exit status."""
import gzip
import json
from pathlib import Path
import re
import sys

COVERAGE = Path(__file__).resolve().parent.parent / 'trigger-completion/cpu15_trigger_cov_pkg.sv'


def require(ok, detail):
    if not ok:
        raise ValueError(detail)


def inventory(s):
    expected = {}
    for group, text in re.findall(r'covergroup (\w+)\b(.*?)endgroup', s, re.S):
        for kind, name in re.findall(r'\b((?:illegal_)?bins) (\w+)\s*=', text):
            expected[group, name] = kind == 'illegal_bins'
    require(len(expected) == 66 and sum(expected.values()) == 4, 'Unexpected coverage inventory')
    return expected


def check_coverage(path, expected):
    bins = {}
    if path.is_file():
        content = path.read_text()
    else:
        with gzip.open(str(path)+'.gz', 'rt') as f:
            content = f.read()
    for line in content.split('\n'):
        if not line.startswith("C '"):
            continue
        data, n = line[3:].rsplit("' ", 1)
        fields = dict(x.split('\x02', 1) for x in data.split('\x01') if x)
        if fields.get('t') != 'covergroup' or not fields.get('f', '').endswith(COVERAGE.name):
            continue
        group = fields['page'].split('::')[-1]
        key = (group, fields['B'])
        actual_illegal = fields.get('Bt') == 'illegal'
        count = int(n)
        require(key not in bins and key in expected and actual_illegal == expected[key],
                f'{path.name}: unexpected bin {key}')
        require(count == 0 if actual_illegal else count > 0, f'{path.name}: incorrect hit count for {key}')
        bins[key] = count
    require(bins.keys() == expected.keys(), f'{path.name}: missing native coverage points')
    return {'ordinary_hit': 62, 'illegal_hit': 0}


def read_rows(log, name):
    return [dict((k, int(v)) for k, v in re.findall(r'(\w+)=(\d+)', line))
            for line in re.findall(r'^'+name+r' (.+)$', log, re.M)]


def check_run(out, width, seed, expected):
    base = f'{width}-{seed}'
    require((out / f'{base}.exit').read_text().strip() == '0', f'{base}: simulation failed')
    log = (out / f'{base}.log').read_text()
    require('%Fatal' not in log and '%Error' not in log, f'{base}: simulator error')
    require(read_rows(log, 'CPU15_TRIGGER_BEGIN') == [{'seed': seed, 'width': width}], f'{base}: wrong profile')
    cases = read_rows(log, 'CPU15_TRIGGER_CASE')
    require([r['case'] for r in cases] == list(range(16)) and
            all(r['records'] == 61 and r['stores'] == 11 for r in cases), f'{base}: wrong architectural product')
    rows = read_rows(log, 'CPU15_TRIGGER_MATRIX')
    require([r['case'] for r in rows] == list(range(8, 16)), f'{base}: missing state-return products')
    for n, row in enumerate(rows):
        mode, target = n // 4, n % 4 + 1
        p, a, start = (row[key] for key in ('physical_cycle','notification_cycle','wait_start'))
        require(row['mode'] == mode and row['target'] == row['physical_state'] == target and
                (a, row['notification_state']) == ((0, 0) if target == 4 else (p+1, target)) and
                0 < start <= p - 8*mode and
                (row['pseudo'] == row['prefetches'] == 0 if target == 1 else
                 row['pseudo'] >= 9 and row['prefetches'] == 2),
                f'{base}: invalid physical-return/notification boundary for case {n+8}')
    passed = read_rows(log, 'CPU15_TRIGGER_PASS')
    metrics = {'cases': 16, 'architectural_records': 976, 'trace_comparisons': 915, 'coherent_stores': 176,
               'physical_writes': 176, 'coverage_hit': 62, 'coverage_defined': 62}
    require(len(passed) == 1 and all(passed[0].get(k) == v for k, v in metrics.items()),
            f'{base}: architectural/coverage summary mismatch')
    return dict(width=width, seed=seed, totals=passed[0], matrix=rows,
                native_coverage=check_coverage(out / f'{base}.dat', expected))


def main(root):
    out = Path(root)
    expected = inventory(COVERAGE.read_text())
    runs = [check_run(out, width, seed, expected) for width in (4, 6) for seed in (1, 42)]
    print(json.dumps({'scope': 'CPU15 policy ordinary trigger-return state matrix', 'runs': runs}, indent=2))


if __name__ == '__main__':
    main(sys.argv[1])
