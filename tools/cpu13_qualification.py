#!/usr/bin/env python3
"""Recompute finite interaction certificates from canonical executed SV witnesses.

This is evidence bookkeeping, never a CPU/predictor/consistency reference model.
Every required positive run must independently cover its whole configured group.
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
import subprocess
import sys

from cpu13_evidence import ROOT, EvidenceError, validate_run
import cpu13 as advanced

THIS = Path(__file__).resolve()
TOKEN = re.compile(r"[A-Za-z0-9_.:+/-]+\Z")
WITNESS = re.compile(r"CPU(13)_MATRIX id=(CPU(?:13)-V[0-9]{3}) group=([A-Za-z0-9_.-]+) cell=(\S+) checks=([1-9][0-9]*)\Z")


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def local(name: str) -> Path:
    if not isinstance(name, str) or not name or Path(name).is_absolute():
        raise EvidenceError('paths must be repository-relative')
    path = (ROOT / name).resolve()
    if not path.is_relative_to(ROOT) or not path.is_file():
        raise EvidenceError(f'missing or escaping path: {name}')
    return path


def relative(path: Path) -> str:
    return path.relative_to(ROOT).as_posix()


def load(path: Path) -> dict:
    result = json.loads(path.read_text())
    if not isinstance(result, dict):
        raise EvidenceError(f'expected object: {path}')
    return result


def module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


def baseline(cpu: int, manifest: dict) -> None:
    old = load(ROOT / f'cores/cpu{cpu}/verification/canonical-baseline.json')
    if old['cpu'] != cpu or old['schema_version'] != 1:
        raise EvidenceError('mismatched canonical baseline')
    document = load(ROOT/'cores/cpu13/verification/requirements.json')['requirements']
    expected_ids = [f'CPU13-V{i:03d}' for i in range(1,13)] + ['CPU13-G001']
    if [r['id'] for r in document] != expected_ids or old.get('required_scenarios') != expected_ids:
        raise EvidenceError('original CPU13 requirement IDs were removed, added or reordered')
    plan = (ROOT/'cores/cpu13/verification.md').read_text()
    plan_ids = re.findall(r'^\| (CPU13-V[0-9]{3}) \|', plan, re.M)
    if plan_ids != expected_ids[:-1]:
        raise EvidenceError('original CPU13 plan scenario inventory changed')
    plan_interactions = {}
    for line in plan.splitlines():
        if re.match(r'^\| CPU13-V[0-9]{3} \|', line):
            columns = [x.strip() for x in line.strip('|').split('|')]
            if len(columns) != 4:
                raise EvidenceError('malformed original verification table row')
            plan_interactions[columns[0]] = columns[3]
    for row in document:
        if row['required_interactions'] != old['required_interactions'].get(row['id']):
            raise EvidenceError('original mandatory interaction changed: '+row['id'])
        if row['id'] in plan_interactions and row['required_interactions'] != [plan_interactions[row['id']]]:
            raise EvidenceError('ledger is not bound to the original plan interaction')
    runs = {r['name']: r for r in manifest['runs']}
    if len(runs) != len(manifest['runs']):
        raise EvidenceError('duplicate canonical run names')
    for r in old['runs']:
        current = runs.get(r['name'])
        if current is None:
            raise EvidenceError(f'original canonical run removed: {r["name"]}')
        if any(current.get(k) != r.get(k) for k in ('fatal_id', 'standalone_fatal')):
            raise EvidenceError(f'original positive/negative classification changed: {r["name"]}')
        # Stronger numeric checks may be added; execution identity and all old
        # positive/negative acceptance obligations remain mandatory.
        for key, value in r.items():
            if key in ('minimum', 'exact'):
                # Acceptance uses a merged tier+run contract. Checking only
                # explicit old run keys would let a newly added run override
                # weaken an inherited tier gate.
                continue
            elif current.get(key) != value:
                raise EvidenceError(f'original run contract changed: {r["name"]}/{key}')
        previous_tier = old['tiers'][r['tier']]
        current_tier = manifest['tiers'].get(current['tier'], {})
        for kind in ('minimum', 'exact'):
            before = {**previous_tier.get(kind, {}), **r.get(kind, {})}
            after = {**current_tier.get(kind, {}), **current.get(kind, {})}
            if any((after.get(k, -1) < v if kind == 'minimum' else after.get(k) != v)
                   for k, v in before.items()):
                raise EvidenceError(f'original effective {kind} weakened: {r["name"]}')
    for name, tier in old['tiers'].items():
        if name not in manifest['tiers']:
            raise EvidenceError(f'original tier removed: {name}')
        for key, value in tier.items():
            current = manifest['tiers'][name]
            if key == 'minimum':
                if any(current.get(key, {}).get(k, -1) < v for k, v in value.items()):
                    raise EvidenceError(f'original tier minimum weakened: {name}')
            elif key == 'exact':
                if any(current.get(key, {}).get(k) != v for k, v in value.items()):
                    raise EvidenceError(f'original tier exact obligation changed: {name}')
            elif current.get(key) != value:
                raise EvidenceError(f'original tier contract changed: {name}/{key}')


def group_cells(group: dict) -> list[str]:
    axes = group.get('axes')
    if not isinstance(axes, dict) or not axes:
        raise EvidenceError('matrix group needs an ordered finite axis domain')
    count = 1
    for axis, values in axes.items():
        if not TOKEN.fullmatch(axis) or not isinstance(values, list) or not values:
            raise EvidenceError('invalid matrix axis')
        if any(not isinstance(v, str) or not TOKEN.fullmatch(v) for v in values) or len(set(values)) != len(values):
            raise EvidenceError('axis values must be distinct nonempty tokens')
        count *= len(values)
    if count > 1000000:
        raise EvidenceError('review finite domain larger than one million cells')
    product = [','.join(f'{a}={v}' for a, v in zip(axes, values))
               for values in itertools.product(*axes.values())]
    exclusions = group.get('exclusions', [])
    excluded = set()
    for item in exclusions:
        if (not isinstance(item, dict) or item.get('cell') not in product or
                item['cell'] in excluded or len(item.get('reason', '').strip()) < 20):
            raise EvidenceError('invalid, duplicate or unexplained legal-domain exclusion')
        excluded.add(item['cell'])
    required = [c for c in product if c not in excluded]
    declared = group.get('cells')
    if not required or not isinstance(declared, list) or len(set(declared)) != len(declared) or set(declared) != set(required):
        raise EvidenceError('declared cells do not equal the complete legal Cartesian domain')
    if not group.get('description') or not group.get('witness_source'):
        raise EvidenceError('missing matrix behavior/witness source description')
    if not re.fullmatch(r'[A-Za-z0-9_.-]+', group.get('name', '')):
        raise EvidenceError('invalid matrix group name')
    runs = group.get('runs')
    if not isinstance(runs, list) or not runs or len(runs) != len(set(runs)):
        raise EvidenceError('each group needs distinct canonical positive run names')
    return required


def parse_witnesses(text: str, cpu: int) -> dict[tuple[str, str], dict[str, int]]:
    records = {}
    for line in text.splitlines():
        if '_MATRIX ' not in line:
            continue
        match = WITNESS.fullmatch(line)
        if match is None or int(match[1]) != cpu or not match[2].startswith(f'CPU{cpu}-'):
            raise EvidenceError('malformed or wrong-CPU matrix witness')
        key = (match[2], match[3])
        cells = records.setdefault(key, {})
        if match[4] in cells:
            raise EvidenceError(f'duplicate per-run matrix witness: {key}/{match[4]}')
        cells[match[4]] = int(match[5])
    return records


def exact_group(observed: dict[str, int], required: list[str]) -> None:
    if set(observed) != set(required) or any(type(n) is not int or n <= 0 for n in observed.values()):
        missing = sorted(set(required) - set(observed))[:8]
        extra = sorted(set(observed) - set(required))[:8]
        raise EvidenceError(f'incomplete or extra observed cells: missing={missing}, extra={extra}')


def validate_canonical(cpu: int, manifest: dict, name: str) -> tuple[dict, dict, str]:
    document = load(ROOT/'cores/cpu13/verification/requirements.json')['requirements']
    expected_ids = [f'CPU13-V{i:03d}' for i in range(1,13)] + ['CPU13-G001']
    if [r['id'] for r in document] != expected_ids or old.get('required_scenarios') != expected_ids:
        raise EvidenceError('original CPU13 requirement IDs were removed, added or reordered')
    plan = (ROOT/'cores/cpu13/verification.md').read_text()
    plan_ids = re.findall(r'^\| (CPU13-V[0-9]{3}) \|', plan, re.M)
    if plan_ids != expected_ids[:-1]:
        raise EvidenceError('original CPU13 plan scenario inventory changed')
    plan_interactions = {}
    for line in plan.splitlines():
        if re.match(r'^\| CPU13-V[0-9]{3} \|', line):
            columns = [x.strip() for x in line.strip('|').split('|')]
            if len(columns) != 4:
                raise EvidenceError('malformed original verification table row')
            plan_interactions[columns[0]] = columns[3]
    for row in document:
        if row['required_interactions'] != old['required_interactions'].get(row['id']):
            raise EvidenceError('original mandatory interaction changed: '+row['id'])
        if row['id'] in plan_interactions and row['required_interactions'] != [plan_interactions[row['id']]]:
            raise EvidenceError('ledger is not bound to the original plan interaction')
    runs = {r['name']: r for r in manifest['runs']}
    if name not in runs:
        raise EvidenceError(f'undeclared canonical run {name}')
    run = runs[name]
    binary = advanced.binary_path(cpu, run['tier'], manifest['tiers'][run['tier']])
    log = ROOT / f'build/cpu{cpu}/results/{name}.log'
    command, coverage = advanced.run_command(manifest, run, binary)
    p = validate_run(log, binary=binary, coverage=coverage)
    expected = 'expected_failure' if run.get('fatal_id') or run.get('standalone_fatal') else 'pass'
    if p['cpu'] != cpu or p['tier'] != run['tier'] or p['result'] != expected or p['command'] != command:
        raise EvidenceError(f'wrong canonical identity/result/command: {name}')
    text = log.read_text()
    advanced.validate_log(manifest, run, text)
    build = load(local(p['build_manifest']))
    stamp = Path(str(log) + '.run.json')
    record = {'name': name, 'tier': run['tier'], 'result': expected,
              'command': command, 'log': relative(log), 'log_sha256': digest(log),
              'run_provenance': relative(stamp), 'run_provenance_sha256': digest(stamp),
              'build_manifest': p['build_manifest'], 'build_manifest_sha256': digest(local(p['build_manifest'])),
              'binary_sha256': p['binary_sha256'], 'build_fingerprint': p['build_fingerprint']}
    return record, build['inputs']['source_hashes'], text


def matrices(cpu: int) -> dict[str, dict]:
    folder = ROOT / f'cores/cpu{cpu}/verification'
    manifest = advanced.read_manifest(cpu)
    baseline(cpu, manifest)
    domain_path = folder / 'matrix-domains.json'
    domains = load(domain_path)
    reqs = load(folder / 'requirements.json')['requirements']
    exclusions = {r['id'] for r in reqs if r['status'] == 'not_applicable'}
    if exclusions != {'CPU13-V008'}:
        raise EvidenceError('only the original optional CPU13 partial-merge/packing scenario may be inapplicable')
    required = {r['id']: r for r in reqs if '-V' in r['id'] and r['status'] != 'not_applicable'}
    if domains.get('cpu') != cpu or domains.get('schema_version') != 1 or set(domains.get('requirements', {})) != set(required):
        raise EvidenceError('matrix inventory must preserve every applicable original scenario')
    groups = {}
    for rid, definition in domains['requirements'].items():
        if definition.get('interaction') not in required[rid]['required_interactions']:
            raise EvidenceError(f'{rid}: original mandatory interaction is not bound')
        if not definition.get('groups'):
            raise EvidenceError(f'{rid}: empty matrix groups')
        for g in definition['groups']:
            key = (rid, g.get('name'))
            if key in groups:
                raise EvidenceError(f'{rid}: duplicate matrix group')
            groups[key] = (g, group_cells(g))
    runs = {}
    known = set(groups)
    for name in sorted({n for g, _ in groups.values() for n in g['runs']}):
        record, sources, text = validate_canonical(cpu, manifest, name)
        if record['result'] != 'pass':
            raise EvidenceError('negative run cannot contribute positive matrix coverage')
        witnesses = parse_witnesses(text, cpu)
        if set(witnesses) - known:
            raise EvidenceError(f'{name}: undeclared requirement/group witness')
        allowed = {key for key, (g, _) in groups.items() if name in g['runs']}
        if set(witnesses) != allowed:
            raise EvidenceError(f'{name}: unexpected or omitted configured group')
        runs[name] = record, sources, witnesses
    output = {}
    for rid, definition in domains['requirements'].items():
        cells, observations, sources = {}, {}, {}
        for g in definition['groups']:
            required_cells = groups[rid, g['name']][1]
            witness_path = g['witness_source']
            local(witness_path)
            for name in g['runs']:
                record, bound, witnesses = runs[name]
                if witness_path not in bound:
                    raise EvidenceError(f'{name}: witness source was not compiled/bound')
                observed = witnesses.get((rid, g['name']), {})
                exact_group(observed, required_cells)
                for p, sha in bound.items():
                    if p in sources and sources[p] != sha:
                        raise EvidenceError('inconsistent matrix source snapshots')
                    sources[p] = sha
                observations[name + ':' + g['name']] = dict(record, cells=observed)
                for c, count in observed.items():
                    key = g['name'] + ':' + c
                    cells[key] = cells.get(key, 0) + count
        for p in (THIS, ROOT/'tools/cpu13_evidence.py', domain_path, folder/'canonical-baseline.json', folder.parent/'verification.md'):
            sources[relative(p)] = digest(p)
        output[rid] = {'schema_version': 1, 'cpu': cpu, 'requirement': rid, 'status': 'pass',
                       'scope': 'Complete declared finite legal products; every configured positive covers its own whole group.',
                       'interaction': definition['interaction'], 'source_hashes': sources,
                       'defined': len(cells), 'hit': len(cells), 'unhit': [], 'cells': cells,
                       'groups': definition['groups'], 'runs': observations}
    return output


def write_record(path: Path, record: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(record, indent=2, sort_keys=True)+'\n')


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--cpu', required=True, type=int, choices=(13,))
    p.add_argument('--write', action='store_true')
    p.add_argument('--bind', action='store_true', help='bind measured V rows only; other gates remain independent')
    args = p.parse_args()
    try:
        data = matrices(args.cpu)
        folder = ROOT/f'cores/cpu{args.cpu}/verification'
        document = load(folder/'requirements.json')
        for rid, certificate in data.items():
            destination = folder/'evidence'/f'matrix-{rid.split("-")[1]}.json'
            if args.write:
                write_record(destination, certificate)
            elif load(destination) != certificate:
                raise EvidenceError(f'{rid}: stored certificate differs from recomputed execution')
            if args.bind:
                if not args.write:
                    raise EvidenceError('--bind requires --write')
                row = next(r for r in document['requirements'] if r['id']==rid)
                row.update(status='checked', open=[], evidence=[{'kind':'coverage', 'path':relative(destination),
                    'detail':'Recomputed complete finite legal interaction products from every source-bound canonical positive.'}])
                cells = sorted(certificate['cells'])
                row['interaction_evidence']=[{'interaction':certificate['interaction'],'path':relative(destination),
                                             'required_cells':cells,'hit_cells':cells}]
        if args.bind:
            write_record(folder/'requirements.json',document)
        print(f'PASS CPU{args.cpu}: {len(data)} complete interaction products, {sum(r["defined"] for r in data.values())} legal cells')
        return 0
    except (EvidenceError,OSError,ValueError,KeyError,TypeError,subprocess.SubprocessError) as exc:
        print(f'FAIL qualification: {exc}',file=sys.stderr)
        return 1


if __name__=='__main__':
    raise SystemExit(main())
