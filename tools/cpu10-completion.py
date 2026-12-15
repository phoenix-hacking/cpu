#!/usr/bin/env python3
"""Publish CPU10 milestones while retaining the exact earlier qualification.

The historical gate already ran successfully. Reuse requires its complete
source identity, transcript, and fixed starting Git tree. Current CPU10 proof,
OS, graduation and negative-control validators execute independently.
"""
from __future__ import annotations

import argparse
import copy
import gzip
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tools'))
SELF = Path(__file__).resolve()
OUT = ROOT / 'verification/cpu10-completion'
BASE = '50823858c35dd3f10151d935ee955a07d4f22c93'
TREE = '54e90457c63e3da2b755eeafc99c1db7b03e243d'
COUNT = 15298
LEDGER = 'cores/cpu10/verification/requirements.json'
TARGETS = ['CPU10-G007', 'CPU10-G008', 'CPU10-G009']
FROZEN = {'Makefile', 'README.md', 'cores/cpu10/README.md',
          'cores/cpu10/validation.md', LEDGER, 'curriculum/cpus.json',
          'verification/suite-index.json'}
PROPOSALS = {
    'CPU10-G007': 'cores/cpu10/verification/backlog7/graduation/proposed-rows.json',
    'CPU10-G008': 'cores/cpu10/verification/backlog7/formal/proposed-rows.json',
    'CPU10-G009': 'cores/cpu10/verification/backlog7/boot/proposed-rows.json',
}
BOOT_SCOPE = (
    'One cold boot of unchanged production RTL through OpenSBI 1.6 and Linux 6.12.60 to checked userspace. '
    'The exact clock-only simulator resumes an unbroken checkpoint chain; no CPU model or warm guest is '
    'substituted. SMP guests pin processes to both harts, independently check getcpu, and verify the shared atomic '
    'sum of 1024. Per-hart S/U retirement, Sv39, traps, normal simulator exit and a named malformed-DTB input '
    'negative are required. This is external integration evidence, separate from protocol/order coverage, formal '
    'proof, graduation and physical signoff.')


def read(path):
    return json.loads(Path(path).read_text())


def write(path, value):
    Path(path).write_text(json.dumps(value, sort_keys=True, indent=2) + '\n')


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def digest(data):
    return hashlib.sha256(data).hexdigest()


def blob(data):
    return hashlib.sha1(b'blob ' + str(len(data)).encode() + b'\0' + data).hexdigest()


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, ROOT / path)
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


def safe_name(name):
    if not isinstance(name, str) or Path(name).is_absolute() or any(
            part in ('', '.', '..') or '\0' in part for part in name.split('/')):
        raise ValueError('Unsafe evidence path')
    return name


def tree_hash(files):
    """Reconstruct Git's directory order, modes and object identities."""
    root = {}
    for name, entry in files.items():
        parts = safe_name(name).split('/')
        if (set(entry) != {'mode', 'git_blob_sha1'} or
                entry['mode'] not in ('100644', '100755', '120000') or
                re.fullmatch('[0-9a-f]{40}', entry['git_blob_sha1']) is None):
            raise ValueError('Malformed historical tree entry')
        node = root
        for part in parts[:-1]:
            node = node.setdefault(part, {})
            if not isinstance(node, dict):
                raise ValueError('Historical file/directory conflict')
        if parts[-1] in node:
            raise ValueError('Duplicate historical path')
        node[parts[-1]] = (entry['mode'], entry['git_blob_sha1'])

    def encode(nodes):
        data = bytearray()
        ordered = sorted(nodes.items(), key=lambda item:
                         (item[0] + ('/' if isinstance(item[1], dict) else '')).encode())
        for name, child in ordered:
            mode, oid = ('40000', encode(child)) if isinstance(child, dict) else child
            data.extend(mode.encode() + b' ' + name.encode() + b'\0' + bytes.fromhex(oid))
        raw = bytes(data)
        return hashlib.sha1(b'tree ' + str(len(raw)).encode() + b'\0' + raw).hexdigest()

    return encode(root)


def baseline():
    base = read(OUT / 'baseline.json')
    raw = gzip.decompress((OUT / 'historical-file-inventory.json.gz').read_bytes())
    inventory = json.loads(raw)
    if (base['baseline_commit'] != BASE or base['root_tree_sha1'] != TREE or
            base['inventory_files'] != COUNT or base['inventory_sha256'] != digest(raw) or
            base['before_open'] != 3 or base['repository_before_open'] != 20 or
            base['open_ids'] != TARGETS or set(base['files']) != FROZEN or
            inventory['baseline_commit'] != BASE or inventory['root_tree_sha1'] != TREE or
            len(inventory['files']) != COUNT or tree_hash(inventory['files']) != TREE):
        raise ValueError('CPU10 starting contract or fixed Git tree changed')
    return base, inventory['files']


def projected(name, base):
    safe_name(name)
    if name in base['files']:
        entry = base['files'][name]
        expected = 'verification/cpu10-completion/baseline-files/' + name + '.gz'
        if entry['archive'] != expected:
            raise ValueError('Historical projection redirected')
        data = gzip.decompress((ROOT / expected).read_bytes())
        if digest(data) != entry['sha256'] or blob(data) != entry['git_blob_sha1']:
            raise ValueError('Historical original changed: ' + name)
        return data
    path = ROOT / name
    return os.readlink(path).encode() if path.is_symlink() else path.read_bytes()


def retained_history():
    """Validate the original completed execution without rerunning it."""
    base, files = baseline()
    for name, entry in files.items():
        if blob(projected(name, base)) != entry['git_blob_sha1']:
            raise ValueError('Earlier source/evidence changed: ' + name)
    receipt = read(ROOT / 'verification/cpu09-completion/results.json')
    log = ROOT / 'verification/cpu09-completion/checks.log'
    if (sha(ROOT / 'verification/cpu09-completion/results.json') != base['prior_publication_sha256'] or
            sha(log) != base['prior_checks_log_sha256'] or receipt['checks_log_sha256'] != sha(log) or
            receipt['status'] != 'pass' or receipt['after_open'] != 0 or
            receipt['repository_after_open'] != 20 or
            receipt['closed_ids'] != ['CPU09-G007', 'CPU09-G008', 'CPU09-G009']):
        raise ValueError('Prior completed CPU9 publication or transcript changed')
    for name, expected in receipt['source_hashes'].items():
        if name not in files or digest(projected(name, base)) != expected:
            raise ValueError('Prior execution input no longer matches: ' + name)
    text = log.read_text()
    commands = [json.loads(line) for line in re.findall(r'^COMMAND (\[.*\])$', text, re.M)]
    # The retained CPU8 receipt line precedes CPU9's current commands.
    if commands[-len(receipt['commands']):] != receipt['commands'] or \
            'PASS CPU9 incremental publication controls=' not in text:
        raise ValueError('Prior command or negative-control transcript incomplete')
    return {'baseline_commit': BASE, 'root_tree_sha1': TREE, 'verified_files': COUNT,
            'publication_sha256': base['prior_publication_sha256'],
            'transcript_sha256': base['prior_checks_log_sha256'],
            'prior_execution_reused': True}


def result_for(identity):
    directory = Path(PROPOSALS[identity]).parent
    return read(ROOT / directory / ('qualification.json' if identity.endswith('G007') else 'results.json'))


def canonical_proposal(original, result=None):
    identity = original['id']
    data = result_for(identity) if result is None else result
    if (data['cpu'] != 10 or data['status'] != 'pass' or
            data['requirements_closed'] != [identity] or not data['cells'] or
            len(data['cells']) != len(set(data['cells'])) or not data['source_hashes']):
        raise ValueError('Incomplete or wrong CPU10 prerequisite: ' + identity)
    if identity == 'CPU10-G007':
        gate = module('cpu10_publication_graduation', 'tools/cpu10-backlog7-graduation.py')
        if data['scope'] != gate.SCOPE:
            raise ValueError('Graduation scope changed')
        return gate.proposed(data)
    if identity == 'CPU10-G008':
        gate = module('cpu10_publication_formal', 'tools/cpu10-backlog7-formal-completion.py')
        scope = gate.SCOPE
    elif identity == 'CPU10-G009':
        scope = BOOT_SCOPE
    else:
        raise ValueError('Unexpected CPU10 prerequisite')
    if data['scope'] != scope:
        raise ValueError('Qualification scope changed: ' + identity)
    path = str(Path(PROPOSALS[identity]).parent / 'results.json')
    cells = sorted(data['cells'])
    row = copy.deepcopy(original)
    row.update(status='checked', open=[], inapplicability_reason=None,
               evidence=[{'kind': 'formal' if identity.endswith('G008') else 'coverage',
                          'path': path, 'detail': scope}],
               interaction_evidence=[{'interaction': text, 'path': path,
                                      'required_cells': cells, 'hit_cells': cells}
                                     for text in row['required_interactions']])
    return row


def validate_rows(before, after, proposals):
    if [r['id'] for r in before] != [r['id'] for r in after] or len(before) != 21:
        raise ValueError('Original CPU10 inventory changed')
    closed = []
    for old, new in zip(before, after):
        identity = old['id']
        if any(old[k] != new[k] for k in ('id', 'title', 'required_interactions')):
            raise ValueError('Original CPU10 obligation changed: ' + identity)
        if identity not in TARGETS or new['status'] == 'open':
            if old != new:
                raise ValueError('Previously checked or unfinished row changed: ' + identity)
        else:
            if (old['status'] != 'open' or new['status'] != 'checked' or new.get('documentary') or
                    new['open'] or new != proposals.get(identity)):
                raise ValueError('Incomplete or noncanonical CPU10 closure: ' + identity)
            closed.append(identity)
    if 'CPU10-G007' in closed and set(closed) != set(TARGETS):
        raise ValueError('Graduation precedes its formal or OS prerequisite')
    return closed


def commands(closed):
    result = []
    for identity, tool, extra in [
        ('CPU10-G009', 'cpu08-10-backlog7-boot.py', ['--cpu', '10']),
        ('CPU10-G008', 'cpu10-backlog7-formal-completion.py', []),
        ('CPU10-G007', 'cpu10-backlog7-graduation.py', []),
    ]:
        if identity in closed:
            result.extend([['python3', 'tools/' + tool, action, *extra]
                           for action in ['check', 'self-test']])
    result.append(['python3', 'tools/coverage-audit.py', '--cpu', '10', '--validate-evidence'])
    result.append(['python3', 'tools/check-curriculum.py'])
    if 'CPU10-G007' in closed:
        result.append(['make', '--no-print-directory', 'graduation', 'CPU=10'])
    return result


def snapshot():
    base, files = baseline()
    before = json.loads(projected(LEDGER, base))['requirements']
    after = read(ROOT / LEDGER)['requirements']
    proposals = {}
    paths = {SELF, *(ROOT / p for p in FROZEN), ROOT / 'tools/coverage-audit.py'}
    paths.update(p for p in OUT.rglob('*') if p.is_file() and
                 p.name not in ('results.json', 'checks.log') and '__pycache__' not in p.parts)
    for row in after:
        if row['id'] in TARGETS and row['status'] == 'checked':
            original = next(r for r in before if r['id'] == row['id'])
            expected = canonical_proposal(original)
            path = ROOT / PROPOSALS[row['id']]
            if read(path) != [expected]:
                raise ValueError('Noncanonical proposal: ' + row['id'])
            proposals[row['id']] = expected
            paths.add(path)
            # Validators consume nested solver/boot receipts, raw logs and
            # witnesses as well as source manifests. Freeze the complete owned
            # archive during publication, including artifacts not repeated in
            # the result's source_hashes dictionary.
            paths.update(p for p in path.parent.rglob('*')
                         if p.is_file() and '__pycache__' not in p.parts)
            for evidence in expected['evidence']:
                ep = ROOT / safe_name(evidence['path'])
                paths.add(ep)
                if evidence['kind'] in ('coverage', 'formal', 'assertion'):
                    paths.update(ROOT / safe_name(p) for p in read(ep)['source_hashes'])
    closed = validate_rows(before, after, proposals)
    audit = module('cpu10_publication_audit', 'tools/coverage-audit.py')
    stages = []
    for cpu in range(1, 29):
        name = f'cores/cpu{cpu:02d}/' + ('sync' if 24 <= cpu <= 26 else 'verification') + '/requirements.json'
        paths.add(ROOT / name)
        if cpu != 10 and blob((ROOT / name).read_bytes()) != files[name]['git_blob_sha1']:
            raise ValueError('Unrelated canonical ledger changed: ' + name)
        stages.append(audit.audit(cpu, cpu == 10))
    remaining = sum(s['open'] for s in stages)
    if remaining != 20 - len(closed) or stages[9]['open'] != 3 - len(closed):
        raise ValueError('Remaining count differs from measured closures')
    return {'schema_version': 1, 'status': 'pass', 'baseline_commit': BASE,
            'before_open': 3, 'closed_ids': closed, 'after_open': 3 - len(closed),
            'repository_before_open': 20, 'repository_after_open': remaining,
            'commands': commands(closed), 'stages': stages,
            'source_hashes': {str(p.relative_to(ROOT)): sha(p) for p in sorted(paths)}}


def controls():
    base, files = baseline()
    before = json.loads(projected(LEDGER, base))['requirements']
    after = read(ROOT / LEDGER)['requirements']
    proposals = {r['id']: canonical_proposal(next(x for x in before if x['id'] == r['id']))
                 for r in after if r['id'] in TARGETS and r['status'] == 'checked'}
    validate_rows(before, after, proposals)
    rejected = 0

    def reject(callback):
        nonlocal rejected
        try:
            callback()
        except (ValueError, KeyError, TypeError):
            rejected += 1
        else:
            raise ValueError('Damaged publication control was accepted')

    reject(lambda: validate_rows(before, after[:-1], proposals))
    reject(lambda: validate_rows(before, after + [after[0]], proposals))
    for i in range(len(after)):
        for field, value in [('title', 'weakened'), ('required_interactions', []),
                             ('status', 'not_applicable'), ('documentary', True)]:
            damaged = copy.deepcopy(after)
            damaged[i][field] = value
            if damaged != after:
                reject(lambda: validate_rows(before, damaged, proposals))
    for identity, proposal in proposals.items():
        index = next(i for i, r in enumerate(after) if r['id'] == identity)
        for field, value in [('open', ['unfinished']), ('evidence', []), ('interaction_evidence', [])]:
            damaged = copy.deepcopy(after)
            damaged[index][field] = value
            reject(lambda: validate_rows(before, damaged, proposals))
        damaged_result = result_for(identity)
        damaged_result['scope'] = 'Unrestricted correctness'
        original = next(r for r in before if r['id'] == identity)
        reject(lambda: canonical_proposal(original, damaged_result))
    damaged_tree = copy.deepcopy(files)
    damaged_tree[next(iter(damaged_tree))]['git_blob_sha1'] = '0' * 40
    if tree_hash(damaged_tree) == TREE:
        raise ValueError('Damaged historical tree accepted')
    rejected += 1
    print('PASS CPU10 original-contract, canonical-evidence and historical-tree controls=' + str(rejected))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['run', 'check', 'self-test', 'inventory'])
    parser.add_argument('--command-timeout', type=int, default=180)
    args = parser.parse_args()
    if args.command_timeout <= 0:
        parser.error('--command-timeout must be positive')
    if args.action == 'self-test':
        controls()
        return
    before = snapshot()
    if args.action == 'inventory':
        print(json.dumps({k: v for k, v in before.items() if k not in ('stages', 'source_hashes')}, indent=2))
        return
    if args.action == 'check' and read(OUT / 'results.json') != {
            **before, 'checks_log_sha256': sha(OUT / 'checks.log')}:
        raise ValueError('Changed CPU10 publication inputs or transcript')
    history = retained_history()
    output = ['REUSED_HISTORICAL_EXECUTION ' + json.dumps(history, sort_keys=True)]
    print(f'PASS retained complete prior publication; {COUNT} original Git blobs verified', flush=True)
    for index, command in enumerate(before['commands'], 1):
        print(f"CHECK {index}/{len(before['commands'])}: " + json.dumps(command), flush=True)
        started = time.monotonic()
        result = subprocess.run(command, cwd=ROOT, text=True, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, timeout=args.command_timeout)
        output.append('COMMAND ' + json.dumps(command) + '\n' + result.stdout)
        if result.returncode:
            raise ValueError('CPU10 qualification failed:\n' + result.stdout[-16000:])
        print(result.stdout.strip(), flush=True)
        print(f'CHECK {index} completed in {time.monotonic() - started:.2f}s', flush=True)
    control = subprocess.run([sys.executable, str(SELF), 'self-test'], cwd=ROOT, text=True,
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                             timeout=args.command_timeout)
    if control.returncode:
        raise ValueError(control.stdout)
    output.append(control.stdout)
    print(control.stdout.strip(), flush=True)
    if snapshot() != before:
        raise ValueError('CPU10 publication inputs changed during validation')
    if args.action == 'run':
        (OUT / 'checks.log').write_text('\n'.join(output) + '\n')
        write(OUT / 'results.json', {**before, 'checks_log_sha256': sha(OUT / 'checks.log')})
    print(f"PASS CPU10 publication: {len(before['closed_ids'])} closed; "
          f"{before['after_open']} CPU10 opens; {before['repository_after_open']} repository opens")


if __name__ == '__main__':
    main()
