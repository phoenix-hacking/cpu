"""Check the published campaign ledger against the current tree, without simulation."""
import csv
import hashlib
import json
import re
import runpy
import sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SNAPSHOT = ROOT / 'verification/standalone'
runner = runpy.run_path(str(ROOT / 'tools/standalone-uvm.py'))


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def require(valid, message):
    if not valid:
        raise ValueError(message)


def key(row):
    return row['cpu'], row['environment']


def counts(hits):
    return dict(hit=sum(value > 0 for value in hits.values()), bins=len(hits),
                samples=sum(hits.values()), hits_sha256=digest(hits))


def main():
    snapshot = json.loads((SNAPSHOT / 'results.json').read_text())
    runs = defaultdict(list)
    with (SNAPSHOT / 'runs.csv').open(newline='') as stream:
        for row in csv.DictReader(stream):
            fatal = None if row['expected_fatal'] == '-' else row['expected_fatal']
            db = None if row['coverage_sha256'] == '-' else row['coverage_sha256']
            require(bool(fatal) != bool(db), 'Coverage must come only from positive runs')
            require(all(re.fullmatch('[a-f0-9]{64}', h) for h in [row['log_sha256'], db] if h),
                    'Malformed run digest')
            runs[key(row)].append(dict(name=row['name'], exit=int(row['exit']), expected_fatal=fatal,
                                       log=row['log_sha256'], coverage=db))
    hits = defaultdict(lambda: defaultdict(dict))
    with (SNAPSHOT / 'bins.csv').open(newline='') as stream:
        for row in csv.DictReader(stream):
            bins = hits[key(row)][int(row['profile'])]
            name = row['ordinary_bin']
            require(name not in bins and int(row['hits']) >= 0, f'Duplicate or invalid bin {name}')
            bins[name] = int(row['hits'])

    expected = [(f'cpu{i:02}', 'native') for i in range(1, 15)] + [('cpu14', 'full-core'), ('cpu14', 'width')]
    require(set(runs) == set(hits) == set(expected), 'Campaign inventory changed')
    require([(r['stage'], r['environment']) for r in snapshot['campaigns']] == expected,
            'Missing or reordered campaign summary')
    positives = negatives = 0
    for record, campaign in zip(snapshot['campaigns'], expected):
        cpu, env = campaign
        n, whole, width = int(cpu[3:]), env != 'native', env == 'width'
        sources = runner['inputs'](ROOT / 'cores' / cpu, whole, width=width)
        require(digest(sources) == record['current_sources_sha256'], f'{campaign} changed inputs')
        prior = record['measured_differences']
        require(set(prior) == set(record['guard_only_changes'] + record.get('uninstantiated_legacy_inputs', []))
                and set(prior) <= set(sources), f'{campaign} input differences')
        require(digest({**sources, **prior}) == record['measured_sources_sha256'], 'Measured input hash')
        _, plan, _ = runner['width_contracts']() if width else runner['contracts'](n, whole)
        require(digest(plan) == record['contracts_sha256'], f'{campaign} changed contract')
        rows = runs[campaign]
        require(digest(rows) == record['runs_sha256'], f'{campaign} altered run ledger')
        require([(r['name'], r.get('fatal_id')) for r in plan] ==
                [(r['name'], r['expected_fatal']) for r in rows], f'{campaign} test mismatch')
        negative = sum(bool(r['expected_fatal']) for r in rows)
        require((len(rows) - negative, negative) == (record['positive'], record['negative']),
                f'{campaign} outcome mismatch')
        negatives += negative
        positives += len(rows) - negative
        profiles = hits[campaign]
        require(set(profiles) == set(range(4 if whole else 1)), f'{campaign} profile inventory')
        require({str(k): counts(v) for k, v in profiles.items()} == record['coverage'],
                f'{campaign} coverage mismatch')
        if not whole:
            require(len(profiles[0]) == runner['BINS'][n], f'{campaign} bin count')
            runner['require_hits'](n, profiles)

    union = runner['fullcore_union'](hits['cpu14', 'full-core'], hits['cpu14', 'width'])
    for profile, bins in union.items():
        lane = next(v for name, v in bins.items() if name.endswith('::lane_cg.lane_length.<each_lane[5],compressed>'))
        require(dict(counts(bins), compressed_lane_6=lane) == snapshot['cpu14_combined_profiles'][str(profile)],
                'CPU14 combined profile mismatch')
    require((positives, negatives) == (snapshot['positive'], snapshot['expected_rejections']), 'Totals differ')
    print(f'PASS ledger consistency, {positives} positive, {negatives} intentional rejections, 4 CPU14 profiles')


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, KeyError) as exc:
        sys.exit(f'Ledger audit failed: {exc}')
