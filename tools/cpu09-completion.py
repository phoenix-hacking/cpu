#!/usr/bin/env python3
"""Revalidate incremental CPU9 closures and the unchanged CPU8 publication.

Every original blob and its fixed Git tree are checked on each publication.
The completed historical execution is retained once and reused only for that
identical view; the explicit history action forces an unchanged full replay.
New CPU9 evidence never rewrites earlier receipts or requirements.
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
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
# Imported project validators share helper modules from tools/.
if str(ROOT / 'tools') not in sys.path:
    sys.path.insert(0, str(ROOT / 'tools'))
SELF = Path(__file__).resolve()
OUT = ROOT / 'verification/cpu09-completion'
BASE = '38bb58a2c8a861508a74c2753fefc916e8817758'
TREE = '7a1b64e12ed586dfd49e5700d259210f193035db'
HISTORY_COMMAND = ['python3', 'tools/cpu08-completion.py', 'check']
HISTORY_OUT = OUT / 'history'
# The original CPU9 runner is already executing the complete historical gate.
# Seeding must consume that exact runner and a completed source-bound result.
SEED_RUNNER_SHA256 = 'f015144ba5c1ae37146cac7358904fd600add2e999f403954b0d324842a0687c'
HISTORY_ARTIFACTS = {
    'publication': 'initial-publication.json',
    'publication_log': 'initial-checks.log.gz',
    'runner': 'initial-runner.py.gz',
    'transcript': 'cpu08-replay.log.gz',
}
TARGETS = ['CPU09-G007', 'CPU09-G008', 'CPU09-G009']
FROZEN = {'Makefile', 'README.md', 'cores/cpu09/README.md',
          'cores/cpu09/validation.md', 'cores/cpu09/verification/requirements.json',
          'curriculum/cpus.json', 'verification/suite-index.json'}
PROPOSALS = {
    'CPU09-G007': 'cores/cpu09/verification/backlog7/graduation/proposed-rows.json',
    'CPU09-G008': 'cores/cpu09/verification/backlog7/formal/proposed-rows.json',
    'CPU09-G009': 'cores/cpu09/verification/backlog7/boot/proposed-rows.json',
}


def read(path):
    return json.loads(Path(path).read_text())


def write(path, value):
    Path(path).write_text(json.dumps(value, sort_keys=True, indent=2) + '\n')


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def blob(data):
    return hashlib.sha1(b'blob ' + str(len(data)).encode() + b'\0' + data).hexdigest()


def tree_hash(files):
    """Rebuild Git tree objects, including directory sorting and leaf modes."""
    root = {}
    for name, entry in files.items():
        if not isinstance(name, str):
            raise ValueError('Historical path must be a string')
        parts = name.split('/')
        if (any(p in ('', '.', '..') or '\0' in p for p in parts)
                or set(entry) != {'mode', 'git_blob_sha1'}
                or entry['mode'] not in ('100644', '100755', '120000')
                or not re.fullmatch('[0-9a-f]{40}', entry['git_blob_sha1'])):
            raise ValueError('Malformed historical Git tree entry')
        node = root
        for part in parts[:-1]:
            child = node.setdefault(part, {})
            if not isinstance(child, dict):
                raise ValueError('Historical path is both a file and directory')
            node = child
        if parts[-1] in node:
            raise ValueError('Duplicate or conflicting historical path')
        node[parts[-1]] = (entry['mode'], entry['git_blob_sha1'])

    def encode(nodes):
        content = bytearray()
        ordered = sorted(nodes.items(), key=lambda item:
                         (item[0] + ('/' if isinstance(item[1], dict) else '')).encode())
        for name, child in ordered:
            mode, oid = ('40000', encode(child)) if isinstance(child, dict) else child
            content.extend(mode.encode() + b' ' + name.encode() + b'\0' + bytes.fromhex(oid))
        raw = bytes(content)
        return hashlib.sha1(b'tree ' + str(len(raw)).encode() + b'\0' + raw).hexdigest()

    return encode(root)


def validate_tree(files):
    if len(files) != 14888 or tree_hash(files) != TREE:
        raise ValueError('Historical inventory does not reconstruct the fixed original Git tree')


def module(name, path):
    spec = importlib.util.spec_from_file_location(name, ROOT / path)
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


def baseline():
    record = read(OUT / 'baseline.json')
    raw = gzip.decompress((OUT / 'historical-file-inventory.json.gz').read_bytes())
    inventory = json.loads(raw)
    if (record.get('baseline_commit') != BASE or record.get('root_tree_sha1') != TREE
            or record.get('before_open') != 3 or record.get('repository_before_open') != 23
            or set(record.get('files', {})) != FROZEN
            or record.get('inventory_files') != 14888
            or inventory.get('baseline_commit') != BASE
            or inventory.get('root_tree_sha1') != TREE
            or len(inventory.get('files', {})) != 14888
            or hashlib.sha256(raw).hexdigest() != record.get('inventory_sha256')):
        raise ValueError('Changed CPU9 publication baseline or inventory')
    validate_tree(inventory['files'])
    # CPU9's boot/adversarial archives were added after the frozen CPU8 receipt,
    # even though they were present at this task's starting commit. Validate all
    # of them below, but exclude them from the older publication's directory
    # discovery. They are neither inputs to that receipt nor earlier closures.
    previous = read(ROOT / 'verification/cpu08-completion/results.json')
    previous_inventory = read(ROOT / 'verification/cpu08-completion/historical-file-inventory.json')
    prefixes = ('cores/cpu09/verification/backlog5-boot/',
                'cores/cpu09/verification/backlog7/adversarial/',
                'cores/cpu09/verification/backlog7/boot/')
    omissions = sorted(name for name in inventory['files']
                       if (name.startswith(prefixes) or name == 'tools/cpu09-backlog7-adversarial.py')
                       and name not in previous['source_hashes'])
    if (record.get('cpu8_view_omissions') != omissions
            or set(omissions) & set(previous_inventory['files'])):
        raise ValueError('Historical projection removed a required prior input')
    return record, inventory


def projected(name, record):
    if Path(name).is_absolute() or '..' in Path(name).parts:
        raise ValueError('Unsafe historical path')
    if name in record['files']:
        item = record['files'][name]
        data = gzip.decompress((ROOT / item['archive']).read_bytes())
        if hashlib.sha256(data).hexdigest() != item['sha256'] or blob(data) != item['git_blob_sha1']:
            raise ValueError('Damaged historical source: ' + name)
        return data
    path = ROOT / name
    return os.readlink(path).encode() if path.is_symlink() else path.read_bytes()


def historical_inputs():
    """Validate every original blob; this never executes a historical gate."""
    record, inventory = baseline()
    for name, item in inventory['files'].items():
        validate_blob(name, item, projected(name, record))
    view = {name: item for name, item in inventory['files'].items()
            if name not in record['cpu8_view_omissions']}
    return {
        'baseline_commit': BASE, 'root_tree_sha1': TREE, 'inventory_files': 14888,
        'inventory_sha256': record['inventory_sha256'],
        'cpu8_view_omissions': record['cpu8_view_omissions'],
        'cpu8_view_tree_sha1': tree_hash(view),
        'cpu8_result_sha256': sha(ROOT / 'verification/cpu08-completion/results.json'),
        'cpu8_plan_sha256': sha(ROOT / 'verification/cpu08-completion/closure-plan.json'),
    }


def validate_blob(name, item, data):
    if blob(data) != item['git_blob_sha1']:
        raise ValueError('Earlier source or evidence changed: ' + name)


def historical_command_outputs():
    """Recover each canonical command's output from the immutable CPU8 log."""
    previous = read(ROOT / 'verification/cpu08-completion/results.json')
    wanted = read(ROOT / 'verification/cpu08-completion/closure-plan.json')['commands']
    canonical = (ROOT / 'verification/cpu08-completion/checks.log').read_bytes()
    if (previous['commands'] != wanted
            or hashlib.sha256(canonical).hexdigest() != previous['checks_log_sha256']):
        raise ValueError('Historical command plan or retained output changed')
    text = canonical.decode()
    starts = []
    cursor = 0
    for command in wanted:
        marker = 'COMMAND ' + json.dumps(command) + '\n'
        found = text.find(marker, cursor)
        if found < 0 or (found and text[found - 1] != '\n'):
            raise ValueError('Original historical command receipt is missing')
        starts.append((found, found + len(marker)))
        cursor = found + len(marker)
    finish = re.search(r'^PASS CPU8 completion original-contract and publication-plan controls=\d+$',
                       text[cursor:], re.M)
    if finish is None:
        raise ValueError('Original publication controls are absent')
    ends = [start for start, _ in starts[1:]] + [cursor + finish.start()]
    outputs = [text[start:end].strip() for (_, start), end in zip(starts, ends)]
    if any(not output for output in outputs):
        raise ValueError('Historical command has no retained observed output')
    return wanted, outputs


def extract_historical_transcript(publication, full_log, runner):
    """Accept only the completed original runner's exact historical transcript."""
    if (hashlib.sha256(runner).hexdigest() != SEED_RUNNER_SHA256
            or publication.get('status') != 'pass' or publication.get('baseline_commit') != BASE
            or publication.get('source_hashes', {}).get('tools/cpu09-completion.py') != SEED_RUNNER_SHA256
            or publication.get('checks_log_sha256') != hashlib.sha256(full_log).hexdigest()
            or publication.get('commands') != commands(publication.get('closed_ids', []))):
        raise ValueError('Historical seed is not the completed original publication')
    text = full_log.decode()
    prefix = 'HISTORICAL_BASELINE ' + BASE + '\nCOMMAND ' + json.dumps(HISTORY_COMMAND) + '\n'
    previous = read(ROOT / 'verification/cpu08-completion/results.json')
    terminal = (f"PASS CPU8 completion batch: {previous['newly_checked']} closed; "
                f"{previous['after_open']} CPU1-10 opens; "
                f"{previous['repository_after_open']} repository opens\n")
    if not text.startswith(prefix) or text.count(terminal) != 1:
        raise ValueError('Historical execution is absent, incomplete, or duplicated')
    end = text.index(terminal) + len(terminal)
    transcript, following = text[:end], text[end:]
    _, outputs = historical_command_outputs()
    cursor = len(prefix)
    for output in outputs:
        found = transcript.find(output, cursor)
        if found < 0 or (found and transcript[found - 1] != '\n'):
            raise ValueError('Historical check or negative-control output is absent or out of order')
        cursor = found + len(output)
    controls = re.findall(r'^PASS CPU8 completion original-contract and publication-plan controls=(\d+)$',
                          transcript, re.M)
    actual = [json.loads(line) for line in re.findall(r'^COMMAND (\[.*\])$', following, re.M)]
    current_controls = re.findall(r'^PASS CPU9 incremental publication controls=(\d+)$', following, re.M)
    if (len(controls) != 1 or int(controls[0]) <= 0 or actual != publication['commands']
            or len(current_controls) != 1 or int(current_controls[0]) <= 0
            or not following.endswith('PASS CPU9 incremental publication controls=' + current_controls[0] + '\n')):
        raise ValueError('Completed publication or its required negative controls are missing')
    return transcript.encode()


def expected_history_receipt(identity, packed):
    data = {key: (gzip.decompress(value) if HISTORY_ARTIFACTS[key].endswith('.gz') else value)
            for key, value in packed.items()}
    publication = json.loads(data['publication'])
    transcript = extract_historical_transcript(publication, data['publication_log'], data['runner'])
    if data['transcript'] != transcript:
        raise ValueError('Historical transcript is not the exact completed publication prefix')
    return {
        'schema_version': 1, 'status': 'pass', 'kind': 'retained-historical-publication-execution',
        'historical_inputs': identity, 'command': HISTORY_COMMAND, 'exit_code': 0,
        'seed_runner_sha256': SEED_RUNNER_SHA256,
        'seed_publication_source_fingerprint': hashlib.sha256(
            json.dumps(publication['source_hashes'], sort_keys=True, separators=(',', ':')).encode()).hexdigest(),
        'artifacts': {key: {
            'path': str((HISTORY_OUT / HISTORY_ARTIFACTS[key]).relative_to(ROOT)),
            'sha256': hashlib.sha256(packed[key]).hexdigest(),
            'raw_sha256': hashlib.sha256(data[key]).hexdigest(), 'raw_bytes': len(data[key]),
        } for key in HISTORY_ARTIFACTS},
        'scope': ('One completed execution of the unchanged CPU8 publication gate, including every original '
                  'check and negative-control command. Reuse requires every original projected blob and the '
                  'fixed Git tree, exact historical omissions, canonical command and retained successful '
                  'transcript to remain unchanged. Current CPU9 gates execute separately. No new historical '
                  'execution is claimed by receipt reuse.'),
    }


def validate_history_receipt(receipt, expected):
    if receipt != expected:
        raise ValueError('Historical execution receipt is damaged or its complete input identity changed')


def retained_history():
    identity = historical_inputs()
    packed = {key: (HISTORY_OUT / name).read_bytes() for key, name in HISTORY_ARTIFACTS.items()}
    expected = expected_history_receipt(identity, packed)
    validate_history_receipt(read(HISTORY_OUT / 'receipt.json'), expected)
    return ('REUSED_HISTORICAL_EXECUTION ' + BASE + '\n'
            'Verified all 14,888 original blobs and fixed Git tree ' + TREE + '\n'
            'COMMAND ' + json.dumps(HISTORY_COMMAND) + '\n'
            'RECEIPT_SHA256 ' + sha(HISTORY_OUT / 'receipt.json') + '\n'
            'TRANSCRIPT_SHA256 ' + expected['artifacts']['transcript']['raw_sha256'] + '\n')


def archive_history():
    """Seed once from a completed original run, without re-executing any gate."""
    if (HISTORY_OUT / 'receipt.json').exists():
        print(retained_history(), end='')
        return
    if HISTORY_OUT.exists() and any(HISTORY_OUT.iterdir()):
        raise ValueError('Partial history archive exists; inspect it before seeding')
    identity = historical_inputs()
    publication_raw = (OUT / 'results.json').read_bytes()
    publication = json.loads(publication_raw)
    full_log = (OUT / 'checks.log').read_bytes()
    runner = (ROOT / 'tools/cpu09-completion.py').read_bytes()
    transcript = extract_historical_transcript(publication, full_log, runner)
    for name, expected in publication['source_hashes'].items():
        if Path(name).is_absolute() or '..' in Path(name).parts or sha(ROOT / name) != expected:
            raise ValueError('Original publication source snapshot changed before seeding: ' + name)
    original = module('cpu09_original_publication', 'tools/cpu09-completion.py')
    if publication != {**original.snapshot(), 'checks_log_sha256': hashlib.sha256(full_log).hexdigest()}:
        raise ValueError('Original completed publication does not match its full current snapshot')
    if historical_inputs() != identity:
        raise ValueError('Historical input view changed during seeding')
    raw = {'publication': publication_raw, 'publication_log': full_log,
           'runner': runner, 'transcript': transcript}
    packed = {key: (gzip.compress(value, mtime=0) if HISTORY_ARTIFACTS[key].endswith('.gz') else value)
              for key, value in raw.items()}
    receipt = expected_history_receipt(identity, packed)
    HISTORY_OUT.mkdir(parents=True, exist_ok=True)
    for key, value in packed.items():
        (HISTORY_OUT / HISTORY_ARTIFACTS[key]).write_bytes(value)
    write(HISTORY_OUT / 'receipt.json', receipt)
    print('PASS archived completed original CPU8 execution; no historical gate was rerun')


def history():
    record, inventory = baseline()
    with tempfile.TemporaryDirectory(prefix='cpu09-publication-history-') as directory:
        dest = Path(directory)
        for name, item in inventory['files'].items():
            data = projected(name, record)
            validate_blob(name, item, data)
            if name in record['cpu8_view_omissions']:
                continue
            path = dest / name
            path.parent.mkdir(parents=True, exist_ok=True)
            if item['mode'] == '120000':
                path.symlink_to(data.decode())
            else:
                mode = int(item['mode'], 8) & 0o777
                source = ROOT / name
                if name not in record['files'] and source.stat().st_mode & 0o777 == mode:
                    try:
                        os.link(source, path)
                    except OSError:
                        path.write_bytes(data)
                        path.chmod(mode)
                else:
                    path.write_bytes(data)
                    path.chmod(mode)
        command = HISTORY_COMMAND
        result = subprocess.run(command, cwd=dest, text=True, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, timeout=1800)
        if result.returncode:
            raise ValueError('Earlier publication failed:\n' + result.stdout[-16000:])
    return 'HISTORICAL_BASELINE ' + BASE + '\nCOMMAND ' + json.dumps(command) + '\n' + result.stdout


PREREQUISITE_SCOPES = {
    'CPU09-G008': (
        'Actual unchanged CPU9 backend with two circular entries, four architectural names per integer/FP namespace '
        'and six allocated lifetimes. Both allocation/retirement lanes, all five FU ports, full64-bit values and identity '
        'comparisons. Reset base plus every conjunct of the same invariant and fifteen transition consequences '
        'establish reduced inductive safety for arbitrary result/service delays. Sixteen reset-reachable witnesses '
        'include existing-younger-map retention, both namespaces, physical-slot reuse, completion holes and stale '
        'replies. Separate finite rank and round-robin implications establish eventual drain under stated '
        'request/result/retirement fairness. Two actual source mutations fail at independent map/lifetime observers '
        'and unchanged-source implications pass. No unbounded token exhaustion, unrestricted geometry, ISA or '
        'physical signoff claim.'),
    'CPU09-G009': (
        'One cold boot of unchanged production RTL through OpenSBI 1.6 and Linux 6.12.60 to checked userspace. '
        'The exact clock-only simulator resumes an unbroken checkpoint chain; no CPU model or warm guest is '
        'substituted. SMP guests pin processes to both harts, independently check getcpu, and verify the shared atomic '
        'sum of 1024. Per-hart S/U retirement, Sv39, traps, normal simulator exit and a named malformed-DTB input '
        'negative are required. This is external integration evidence, separate from protocol/order coverage, formal '
        'proof, graduation and physical signoff.'),
}

def canonical_proposal(original, result=None):
    identity = original['id']
    if identity == 'CPU09-G007':
        graduation = module('cpu09_publication_graduation', 'tools/cpu09-backlog7-graduation.py')
        data = read(ROOT / 'cores/cpu09/verification/backlog7/graduation/qualification.json') if result is None else result
        return graduation.proposed(data)
    if identity not in PREREQUISITE_SCOPES:
        raise ValueError('Unexpected new CPU9 closure')
    directory = Path(PROPOSALS[identity]).parent
    path = str(directory / 'results.json')
    data = read(ROOT / path) if result is None else result
    if (data.get('cpu') != 9 or data.get('status') != 'pass'
            or data.get('requirements_closed') != [identity]
            or data.get('scope') != PREREQUISITE_SCOPES[identity]):
        raise ValueError('Closure result changes its identity or reviewed scope: ' + identity)
    cells = sorted(data['cells'])
    row = copy.deepcopy(original)
    row.update(status='checked', open=[], inapplicability_reason=None,
               evidence=[{'kind': 'formal' if identity == 'CPU09-G008' else 'coverage',
                          'path': path, 'detail': data['scope']}],
               interaction_evidence=[{'interaction': interaction, 'path': path,
                                      'required_cells': cells, 'hit_cells': cells}
                                     for interaction in row['required_interactions']])
    return row


def validate_proposal(original, proposal, result=None):
    expected = canonical_proposal(original, result)
    if proposal != [expected]:
        raise ValueError('Proposal changes the original row or complete checked evidence: ' + original['id'])
    return expected


def validate_rows(before, after, proposals):
    if [r['id'] for r in before] != [r['id'] for r in after]:
        raise ValueError('Original CPU9 requirement inventory changed')
    closed = []
    for old, new in zip(before, after):
        identity = old['id']
        if any(old[k] != new[k] for k in ('id', 'title', 'required_interactions')):
            raise ValueError('Original obligation changed: ' + identity)
        if identity not in TARGETS or new['status'] == 'open':
            if old != new:
                raise ValueError('Previously checked or unfinished row changed: ' + identity)
            continue
        if (old['status'] != 'open' or new['status'] != 'checked' or new.get('documentary')
                or new['open'] or new != proposals.get(identity)):
            raise ValueError('Incomplete or noncanonical closure: ' + identity)
        closed.append(identity)
    if 'CPU09-G007' in closed and set(closed) != set(TARGETS):
        raise ValueError('Graduation precedes formal or external OS qualification')
    return closed


def commands(closed):
    result = []
    for identity, tool, extra in [
        ('CPU09-G009', 'cpu08-10-backlog7-boot.py', ['--cpu', '9']),
        ('CPU09-G008', 'cpu09-backlog7-formal-drain.py', []),
        ('CPU09-G007', 'cpu09-backlog7-graduation.py', []),
    ]:
        if identity in closed:
            result.extend([['python3', 'tools/' + tool, action, *extra]
                           for action in ['check', 'self-test']])
    result.append(['python3', 'tools/coverage-audit.py', '--cpu', '9', '--validate-evidence'])
    if 'CPU09-G007' in closed:
        result.append(['make', '--no-print-directory', 'graduation', 'CPU=9'])
    return result


def snapshot():
    base, inventory = baseline()
    audit = module('cpu09_publication_audit', 'tools/coverage-audit.py')
    ledger = 'cores/cpu09/verification/requirements.json'
    before = json.loads(projected(ledger, base))['requirements']
    after = read(ROOT / ledger)['requirements']
    proposals = {}
    paths = {SELF, ROOT / 'Makefile', ROOT / 'README.md', ROOT / 'cores/cpu09/README.md',
             ROOT / 'cores/cpu09/validation.md', ROOT / 'curriculum/cpus.json',
             ROOT / 'verification/suite-index.json', ROOT / 'tools/coverage-audit.py'}
    paths.update(p for p in OUT.rglob('*') if p.is_file()
                 and p.name not in ('results.json', 'checks.log') and '__pycache__' not in p.parts)
    for row in after:
        if row['id'] in TARGETS and row['status'] == 'checked':
            path = ROOT / PROPOSALS[row['id']]
            proposal = read(path)
            original = next(item for item in before if item['id'] == row['id'])
            proposals[row['id']] = validate_proposal(original, proposal)
            paths.add(path)
            for item in row['evidence']:
                evidence_path = ROOT / item['path']
                paths.add(evidence_path)
                if item['kind'] in ('coverage', 'formal', 'assertion'):
                    paths.update(ROOT / p for p in read(evidence_path)['source_hashes'])
    closed = validate_rows(before, after, proposals)
    stages = []
    for cpu in range(1, 29):
        path = f'cores/cpu{cpu:02d}/' + ('sync' if 24 <= cpu <= 26 else 'verification') + '/requirements.json'
        paths.add(ROOT / path)
        if cpu != 9 and blob((ROOT / path).read_bytes()) != inventory['files'][path]['git_blob_sha1']:
            raise ValueError('Unrelated canonical requirement ledger changed: ' + path)
        stages.append(audit.audit(cpu, cpu == 9))
    remaining = sum(r['open'] for r in stages)
    if remaining != 23 - len(closed) or stages[8]['open'] != 3 - len(closed):
        raise ValueError('Remaining requirement count does not match measured closures')
    for path in (ROOT / 'cores/cpu09/verification/closure/g009').glob('*'):
        if path.is_file():
            paths.add(path)
    return {'schema_version': 1, 'status': 'pass', 'baseline_commit': BASE,
            'before_open': 3, 'closed_ids': closed, 'after_open': 3 - len(closed),
            'repository_before_open': 23, 'repository_after_open': remaining,
            'commands': commands(closed), 'stages': stages,
            'source_hashes': {str(p.relative_to(ROOT)): sha(p) for p in sorted(paths)}}


def history_controls():
    identity = historical_inputs()
    packed = {key: (HISTORY_OUT / name).read_bytes() for key, name in HISTORY_ARTIFACTS.items()}
    expected = expected_history_receipt(identity, packed)
    validate_history_receipt(read(HISTORY_OUT / 'receipt.json'), expected)
    rejected = 0

    def reject(callback):
        nonlocal rejected
        try:
            callback()
        except (ValueError, KeyError, TypeError):
            rejected += 1
        else:
            raise ValueError('Damaged historical evidence was accepted')

    for key, value in [('status', 'open'), ('command', []), ('exit_code', 1),
                       ('historical_inputs', {}), ('artifacts', {}), ('seed_runner_sha256', '0' * 64)]:
        damaged = copy.deepcopy(expected)
        damaged[key] = value
        reject(lambda: validate_history_receipt(damaged, expected))
    for key, value in [('root_tree_sha1', '0' * 40), ('cpu8_view_omissions', []),
                       ('cpu8_view_tree_sha1', '0' * 40), ('inventory_files', 14887)]:
        damaged = copy.deepcopy(expected)
        damaged['historical_inputs'][key] = value
        reject(lambda: validate_history_receipt(damaged, expected))
    damaged = dict(packed)
    damaged['transcript'] = gzip.compress(gzip.decompress(packed['transcript'])[:-1], mtime=0)
    reject(lambda: expected_history_receipt(identity, damaged))
    damaged = dict(packed)
    damaged['runner'] = gzip.compress(gzip.decompress(packed['runner']) + b'\n', mtime=0)
    reject(lambda: expected_history_receipt(identity, damaged))

    # These two damaged seeds repair their own log digest. The independent
    # command/completion checks must still reject them.
    original_log = gzip.decompress(packed['publication_log'])
    previous = read(ROOT / 'verification/cpu08-completion/results.json')
    _, outputs = historical_command_outputs()
    missing_command = outputs[1] + '\n'
    missing_terminal = (f"PASS CPU8 completion batch: {previous['newly_checked']} closed; "
                        f"{previous['after_open']} CPU1-10 opens; "
                        f"{previous['repository_after_open']} repository opens\n")
    for marker in (missing_command, missing_terminal):
        altered = original_log.replace(marker.encode(), b'', 1)
        seed = json.loads(packed['publication'])
        seed['checks_log_sha256'] = hashlib.sha256(altered).hexdigest()
        damaged = dict(packed)
        damaged['publication'] = json.dumps(seed).encode()
        damaged['publication_log'] = gzip.compress(altered, mtime=0)
        reject(lambda: expected_history_receipt(identity, damaged))

    record, inventory = baseline()
    name = next(iter(inventory['files']))
    item = inventory['files'][name]
    reject(lambda: validate_blob(name, item, projected(name, record) + b'\0'))
    for field, value in [('mode', '100755' if item['mode'] != '100755' else '100644'),
                         ('git_blob_sha1', '0' * 40)]:
        damaged = dict(inventory['files'])
        damaged[name] = {**item, field: value}
        reject(lambda: validate_tree(damaged))
    damaged = dict(inventory['files'])
    damaged[name + '/conflicting-child'] = item
    reject(lambda: tree_hash(damaged))
    return 'PASS historical receipt, transcript and fixed-tree controls=' + str(rejected)


def controls():
    base, _ = baseline()
    before = json.loads(projected('cores/cpu09/verification/requirements.json', base))['requirements']
    after = read(ROOT / 'cores/cpu09/verification/requirements.json')['requirements']
    proposals = {r['id']: read(ROOT / PROPOSALS[r['id']])[0] for r in after
                 if r['id'] in TARGETS and r['status'] == 'checked'}
    validate_rows(before, after, proposals)
    variants = [after[:-1], after + [copy.deepcopy(after[0])]]
    for field, value in [('title', 'weakened'), ('required_interactions', []),
                         ('status', 'not_applicable'), ('evidence', [])]:
        bad = copy.deepcopy(after)
        bad[0][field] = value
        variants.append(bad)
    for identity in proposals:
        index = next(i for i, r in enumerate(after) if r['id'] == identity)
        for field, value in [('documentary', True), ('open', ['unfinished']), ('evidence', []),
                             ('interaction_evidence', [])]:
            bad = copy.deepcopy(after)
            bad[index][field] = value
            variants.append(bad)
    for bad in variants:
        try:
            validate_rows(before, bad, proposals)
        except (ValueError, KeyError, TypeError):
            continue
        raise ValueError('Damaged publication row accepted')
    proposal_rejections = 0
    for identity, proposed in proposals.items():
        original = next(row for row in before if row['id'] == identity)
        validate_proposal(original, [proposed])
        for field, value in [('documentary', True), ('evidence', []), ('interaction_evidence', [])]:
            damaged = copy.deepcopy(proposed)
            damaged[field] = value
            try:
                validate_proposal(original, [damaged])
            except ValueError:
                proposal_rejections += 1
            else:
                raise ValueError('Changed canonical proposal accepted')
        damaged = copy.deepcopy(proposed)
        damaged['interaction_evidence'][0]['required_cells'] = []
        damaged['interaction_evidence'][0]['hit_cells'] = []
        try:
            validate_proposal(original, [damaged])
        except ValueError:
            proposal_rejections += 1
        else:
            raise ValueError('Jointly shortened complete cell inventory accepted')
        if identity in PREREQUISITE_SCOPES:
            path = Path(PROPOSALS[identity]).parent / 'results.json'
            damaged_result = read(ROOT / path)
            damaged_result['scope'] = 'Unsupported unrestricted correctness claim'
            try:
                canonical_proposal(original, damaged_result)
            except ValueError:
                proposal_rejections += 1
            else:
                raise ValueError('Broadened qualification scope accepted')
    return ('PASS CPU9 incremental publication controls=' + str(len(variants))
            + '; canonical proposal/scope controls=' + str(proposal_rejections)
            + '\n' + history_controls())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['run', 'check', 'history', 'archive-history', 'self-test', 'inventory'])
    parser.add_argument('--command-timeout', type=int, default=180,
                        help='Wall-clock seconds per current archived-evidence check (default: 180)')
    args = parser.parse_args()
    if args.command_timeout <= 0:
        parser.error('--command-timeout must be positive')
    if args.action == 'history':
        print(history())
        return
    if args.action == 'archive-history':
        archive_history()
        return
    if args.action == 'self-test':
        print(controls())
        return
    before = snapshot()
    if args.action == 'inventory':
        print(json.dumps(before, sort_keys=True, indent=2))
        return
    if args.action == 'check' and read(OUT / 'results.json') != {
            **before, 'checks_log_sha256': sha(OUT / 'checks.log')}:
        raise ValueError('Changed CPU9 publication source or evidence snapshot')
    output = [retained_history()]
    print('PASS reused completed CPU8 execution; all 14,888 original blobs and fixed Git tree verified', flush=True)
    for index, command in enumerate(before['commands'], 1):
        print(f"CHECK {index}/{len(before['commands'])} (deadline {args.command_timeout}s): "
              + json.dumps(command), flush=True)
        started = time.monotonic()
        try:
            result = subprocess.run(command, cwd=ROOT, text=True, stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT, timeout=args.command_timeout)
        except subprocess.TimeoutExpired as error:
            output_so_far = error.stdout or b''
            if isinstance(output_so_far, bytes):
                output_so_far = output_so_far.decode(errors='replace')
            raise ValueError('Archived evidence check reached its wall-clock deadline: '
                             + json.dumps(command) + '\n' + output_so_far[-16000:]) from error
        output.append('COMMAND ' + json.dumps(command) + '\n' + result.stdout)
        if result.returncode:
            raise ValueError('Current evidence check failed: ' + json.dumps(command) + '\n' + result.stdout[-16000:])
        print(result.stdout.strip(), flush=True)
        print(f'CHECK {index} completed in {time.monotonic() - started:.2f}s', flush=True)
    output.append(controls())
    print(output[-1], flush=True)
    if snapshot() != before:
        raise ValueError('Publication inputs changed during validation')
    if args.action == 'run':
        (OUT / 'checks.log').write_text('\n'.join(output) + '\n')
        write(OUT / 'results.json', {**before, 'checks_log_sha256': sha(OUT / 'checks.log')})
    print(f"PASS CPU9 publication: {len(before['closed_ids'])} closed; "
          f"{before['after_open']} CPU9 opens; {before['repository_after_open']} repository opens")


if __name__ == '__main__':
    main()
