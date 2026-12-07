#!/usr/bin/env python3
"""Merge every positive CPU13 database and annotate portable source paths.

Raw simulation databases and the raw merged database retain their exact source
names. Only a separate annotation input maps those names to checked local files.
This reporting adapter does not change a simulator, run stamp or coverage goal.
"""
from __future__ import annotations

import argparse
from collections import Counter
import gzip
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import sys
import tempfile

import cpu13 as original
from cpu13_evidence import (EvidenceError, ROOT, _sha256, _tool_info, _write_json,
                            check_build, check_coverage)

THIS = Path(__file__).resolve()
# Annotation dependency from the pinned 5.054 wheel's RECORD. The historical
# build snapshot records the compiler identity, not an independent std-file hash.
STD_SOURCE = '.tools/python/verilator/share/verilator/include/verilated_std.sv'
STD_SHA256 = 'e3ffb681ef4520797c5cbea5131c65c982202c94daa2d2a50071c8de3329be88'


def require(condition: bool, message: str) -> None:
    if not condition:
        raise EvidenceError(message)


def source_catalog(build: dict) -> dict[str, str]:
    inputs = build['inputs']
    catalog = dict(inputs['source_hashes'])
    home = inputs['uvm_home']
    require(isinstance(home, str) and not Path(home).is_absolute(),
            'coverage annotation requires a repository-local UVM installation')
    for name, checksum in inputs['dependency_hashes'].items():
        path = (PurePosixPath(home) / name).as_posix()
        require(path not in catalog or catalog[path] == checksum,
                'source/dependency identity collision: ' + path)
        catalog[path] = checksum
    require(inputs['tool']['version'].startswith('Verilator 5.054 '),
            'standard-source annotation requires the pinned Verilator 5.054')
    require(STD_SOURCE not in catalog or catalog[STD_SOURCE] == STD_SHA256,
            'standard-source identity collision')
    catalog[STD_SOURCE] = STD_SHA256
    return catalog


def validate_inventory(data: dict, records: list[dict]) -> list[dict]:
    """Coverage completion requires exactly the declared positive UVM runs."""
    binary = original.binary_path(13, 'uvm', data['tiers']['uvm'])
    expected = {}
    for run in data['runs']:
        if run['tier'] != 'uvm':
            continue
        command, coverage = original.run_command(data, run, binary)
        if coverage is not None:
            expected[original.relative(coverage)] = command
    observed = [record['coverage'] for record in records]
    require(expected and len(observed) == len(set(observed)) and
            set(observed) == set(expected),
            'coverage inventory omits, duplicates or adds a positive canonical database')
    for record in records:
        require(record['cpu'] == 13 and record['tier'] == 'uvm' and
                record['result'] == 'pass' and
                record['command'] == expected[record['coverage']],
                'coverage is not from the exact positive canonical command')
    return sorted(records, key=lambda record: record['coverage'])


def map_annotation(source: Path, target: Path, catalog: dict[str, str],
                   root: Path = ROOT) -> dict:
    """Change only each counter's f field, checking every local source digest."""
    for name in catalog:
        path = PurePosixPath(name)
        require(not path.is_absolute() and name == path.as_posix() and
                '..' not in path.parts and '.' not in path.parts,
                'noncanonical annotation source in catalog')
    mappings, inverse, prefixes = {}, {}, set()
    seen, kinds = set(), Counter()
    points = total = 0
    try:
        with source.open(encoding='utf-8', newline='') as src, target.open(
                'w', encoding='utf-8', newline='') as dst:
            for line in src:
                if line.startswith('#') or not line.strip():
                    dst.write(line)
                    continue
                require(line.startswith("C '"), 'unexpected coverage record')
                try:
                    key, count = line[3:].rsplit("' ", 1)
                except ValueError as exc:
                    raise EvidenceError('malformed coverage counter') from exc
                require(re.fullmatch(r'[0-9]+\n?', count) is not None,
                        'coverage counter is not a nonnegative integer')
                parts, fields = key.split('\x01'), {}
                for part in parts:
                    if not part:
                        continue
                    require(part.count('\x02') == 1, 'malformed coverage metadata')
                    name, value = part.split('\x02')
                    require(name and name not in fields, 'duplicate coverage metadata')
                    fields[name] = value
                require(fields.get('f') and fields.get('t'), 'coverage source/type missing')
                filename = fields['f']
                if filename not in mappings:
                    path = PurePosixPath(filename)
                    require(filename == path.as_posix() and '..' not in path.parts and
                            '.' not in path.parts, 'noncanonical coverage source path')
                    matches = ([name for name in catalog if filename.endswith('/' + name)]
                               if path.is_absolute() else [filename] if filename in catalog else [])
                    require(len(matches) == 1, 'unknown or ambiguous coverage source: ' + filename)
                    local = matches[0]
                    if path.is_absolute():
                        prefixes.add(filename[:-len(local)])
                        require(len(prefixes) == 1, 'coverage mixes absolute checkout prefixes')
                    require(local not in inverse, 'coverage source remapping collision')
                    checksum = _sha256(root / local, nonempty=True)
                    require(checksum == catalog[local], 'annotation source changed: ' + local)
                    mappings[filename] = {'path': local, 'sha256': checksum,
                        'identity': 'pinned_annotation_dependency' if local == STD_SOURCE
                        else 'recorded_build_input'}
                    inverse[local] = filename
                rewritten = '\x01'.join(
                    'f\x02' + mappings[filename]['path'] if part.startswith('f\x02') else part
                    for part in parts)
                require(rewritten not in seen, 'duplicate mapped coverage counter')
                seen.add(rewritten)
                dst.write("C '" + rewritten + "' " + count)
                points += 1
                total += int(count)
                kinds[fields['t']] += 1
        require(points > 0, 'empty coverage annotation database')
    except BaseException:
        target.unlink(missing_ok=True)
        raise
    return {'points': points, 'counter_total': total,
            'counter_types': dict(sorted(kinds.items())),
            'source_mappings': dict(sorted(mappings.items()))}


def coverage(executable: str, batch_size: int = 8) -> dict:
    require(type(batch_size) is int and 1 <= batch_size <= 16,
            'coverage merge batch size must be in 1..16')
    data = original.read_manifest(13)
    original.check_manifest(data)
    directory = ROOT / 'build/cpu13'
    certificate = directory / 'coverage-report.json'
    certificate.unlink(missing_ok=True)
    binary = original.binary_path(13, 'uvm', data['tiers']['uvm'])
    build = check_build(binary)
    records = validate_inventory(data, check_coverage(binary, directory / 'coverage'))
    catalog = source_catalog(build)
    tool = _tool_info(executable)
    require(tool['version'] == build['inputs']['tool']['version'],
            'coverage tool version differs from the compiled simulator')
    sources = {original.relative(path): _sha256(path) for path in
               (THIS, original.THIS, ROOT / 'tools/cpu13_evidence.py')}
    merged = directory / 'coverage-merged.dat'
    annotation = directory / 'coverage-annotation.dat'
    log = directory / 'coverage-build.log'
    input_records = []
    print(f'CPU13 coverage: validated {len(records)} exact positive databases', flush=True)
    with tempfile.TemporaryDirectory(prefix='cpu13-coverage-', dir=directory) as temporary:
        temp = Path(temporary)
        current, following = temp / 'current.dat', temp / 'following.dat'
        for start in range(0, len(records), batch_size):
            batch = records[start:start + batch_size]
            unpacked = []
            for index, record in enumerate(batch):
                path = ROOT / record['coverage']
                destination = temp / f'positive-{index}.dat'
                require(_sha256(path) == record['coverage_sha256'],
                        'coverage input changed before merging')
                with gzip.open(path, 'rb') as src, destination.open('wb') as dst:
                    shutil.copyfileobj(src, dst)
                unpacked.append(destination)
                input_records.append({key: record[key] for key in
                    ('coverage', 'coverage_sha256', 'log', 'log_sha256', 'build_fingerprint')})
            command = [executable, '--write', str(following)]
            command += ([str(current)] if current.exists() else [])
            command += [str(path) for path in unpacked]
            require(original.execute(command, log) == 0,
                    'coverage merge failed:\n' + original.tail(log))
            os.replace(following, current)
            for path in unpacked:
                path.unlink()
            print(f'CPU13 coverage: merged {start + len(batch)}/{len(records)}', flush=True)
        mapped = map_annotation(current, temp / 'annotation.dat', catalog)
        annotations = temp / 'annotated'
        command = [executable, '--annotate', str(annotations), str(temp / 'annotation.dat')]
        require(original.execute(command, log) == 0,
                'coverage annotation failed:\n' + original.tail(log))
        require(any(annotations.rglob('*')), 'coverage annotation produced no files')
        # A report is only published if inputs and annotation sources stayed fixed.
        require(check_build(binary) == build, 'coverage build changed during reporting')
        for record in input_records:
            require(_sha256(ROOT / record['coverage']) == record['coverage_sha256'] and
                    _sha256(ROOT / record['log']) == record['log_sha256'],
                    'raw coverage/log changed during reporting')
        for entry in mapped['source_mappings'].values():
            require(_sha256(ROOT / entry['path']) == entry['sha256'],
                    'annotation source changed during reporting')
        require(sources == {path: _sha256(ROOT / path) for path in sources},
                'coverage reporter changed during execution')
        os.replace(current, merged)
        os.replace(temp / 'annotation.dat', annotation)
        output = directory / 'coverage-annotated'
        if output.exists():
            shutil.rmtree(output)
        os.replace(annotations, output)
    result = {'schema_version': 1, 'cpu': 13, 'status': 'pass',
              'scope': 'Complete canonical positive UVM inventory; native merge of every counter; source mapping for annotation only. Full-stage graduation is separate.',
              'positive_databases': len(records), 'inputs': input_records,
              'build_fingerprint': build['build_fingerprint'],
              'source_hashes': sources, 'coverage_tool': tool,
              'merged': original.relative(merged), 'merged_sha256': _sha256(merged),
              'annotation': original.relative(annotation),
              'annotation_sha256': _sha256(annotation), **mapped}
    _write_json(certificate, result)
    print(f"PASS CPU13 portable coverage: {len(records)} positive databases, "
          f"{mapped['points']} counters, {len(mapped['source_mappings'])} source files", flush=True)
    return result


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', nargs='?', choices=('coverage',), default='coverage')
    parser.add_argument('--verilator-coverage', default=str(
        ROOT / '.tools/python/verilator/bin/verilator_coverage'))
    parser.add_argument('--batch-size', type=int, default=8)
    args = parser.parse_args()
    try:
        coverage(args.verilator_coverage, args.batch_size)
        return 0
    except (EvidenceError, OSError, ValueError, KeyError, TypeError,
            subprocess.SubprocessError) as exc:
        print('FAIL CPU13 coverage: ' + str(exc), file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
