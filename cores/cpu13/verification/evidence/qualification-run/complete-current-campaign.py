#!/usr/bin/env python3
"""Scratch-only, fail-fast continuation of the already running CPU13 build."""
from pathlib import Path
import hashlib
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import time
from datetime import datetime, timezone

ROOT = Path('/workspace/scratch/670450e651b9/cpu13-development')
BUILD = ROOT / 'build/cpu13'
NAMESPACE = Path('/workspace/scratch/bcbacc1a0112/cpu13-original-env/namespace.py')
STATE = BUILD / 'current-campaign-completion.json'
sys.path.insert(0, str(ROOT / 'tools'))
import cpu13 as original
from cpu13_evidence import check_build


def digest(path):
    with Path(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def now():
    return datetime.now(timezone.utc).isoformat()


state = {'started_at': now(), 'status': 'waiting_for_aligned_smoke', 'steps': []}


def save():
    STATE.write_text(json.dumps(state, indent=2, sort_keys=True) + '\n')


def run(name, command):
    log = BUILD / ('completion-' + name + '.log')
    row = {'name': name, 'command': command, 'started_at': now(), 'log': str(log)}
    state['status'] = 'running_' + name
    state['steps'].append(row)
    save()
    print('START', name, flush=True)
    start = time.monotonic()
    with log.open('w') as stream:
        result = subprocess.run(command, cwd=ROOT, stdout=stream, stderr=subprocess.STDOUT)
    row.update(exit_code=result.returncode, elapsed_seconds=round(time.monotonic()-start, 3),
               completed_at=now(), log_sha256=digest(log))
    save()
    print('END', name, 'exit=' + str(result.returncode), flush=True)
    print('\n'.join(log.read_text(errors='replace').splitlines()[-12:]), flush=True)
    if result.returncode:
        raise RuntimeError(name + ' failed; no subsequent step executed')


def preserve_build():
    data = original.read_manifest(13)
    spec = importlib.util.spec_from_file_location('cpu13_guard_helper', ROOT/'tools/test-cpu13-fusion-smoke.py')
    helper = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(helper)
    selected = helper.smoke_runs(data)
    binary = original.binary_path(13, 'uvm', data['tiers']['uvm'])
    before = check_build(binary)
    directory = binary.parent
    if not directory.is_symlink():
        raise RuntimeError('Expected the known retained temporary UVM build directory')
    temporary = directory.resolve()
    if temporary != Path('/tmp/cpu-curriculum-7-13-uvm'):
        raise RuntimeError('Unexpected temporary directory: ' + str(temporary))
    names = [binary.name, binary.name + '.inputs.json', binary.name + '.build.json']
    preserved = {name: {'sha256': digest(temporary/name), 'bytes': (temporary/name).stat().st_size,
                        'mode': (temporary/name).stat().st_mode & 0o777}
                 for name in names}
    staging = directory.parent / 'uvm-preserved-current'
    staging.mkdir(exist_ok=False)
    for name in names:
        shutil.copy2(temporary/name, staging/name)
        if digest(staging/name) != preserved[name]['sha256']:
            raise RuntimeError('Copied build identity differs: ' + name)
    directory.unlink()
    try:
        staging.rename(directory)
        after = check_build(binary)
        if after != before:
            raise RuntimeError('Build metadata changed during preservation')
        for name in names:
            if digest(directory/name) != preserved[name]['sha256']:
                raise RuntimeError('Preserved build identity differs: ' + name)
            if (directory/name).stat().st_mode & 0o777 != preserved[name]['mode']:
                raise RuntimeError('Preserved build mode differs: ' + name)
        # The strict canonical validator resolves manifests and requires them
        # inside ROOT. Validate only after the real directory is installed,
        # while the original generated directory is still available to roll back.
        controls, _ = helper.positive_controls(data, selected)
        state['smoke_controls'] = {name: row['programs'] for name, row in controls.items()}
        print('PASS original validation: eight current controls, sixteen program observations', flush=True)
    except BaseException:
        if directory.exists():
            directory.rename(staging)
        directory.symlink_to(temporary, target_is_directory=True)
        raise
    generated = [p for p in temporary.rglob('*') if p.is_file() and p.name not in names]
    receipt = {'status': 'pass', 'completed_at': now(), 'temporary_directory': str(temporary),
               'preserved': preserved, 'build_fingerprint': before['build_fingerprint'],
               'removed_generated_files': len(generated),
               'removed_generated_bytes': sum(p.stat().st_size for p in generated)}
    shutil.rmtree(temporary)
    check_build(binary)
    (BUILD/'uvm-build-preservation.json').write_text(json.dumps(receipt, indent=2, sort_keys=True)+'\n')
    state['build_preservation'] = receipt
    save()
    print('PASS preserved validated binary/stamps; removed generated temporary files', flush=True)


try:
    save()
    deadline = time.monotonic() + 9000
    exit_path = BUILD/'fusion-smoke-aligned-campaign.exit'
    while not exit_path.exists():
        if time.monotonic() > deadline:
            raise TimeoutError('Aligned smoke supervisor has not completed')
        time.sleep(2)
    if exit_path.read_text().strip() != '0':
        raise RuntimeError('Aligned smoke campaign did not pass')
    preserve_build()
    run('fusion-guards', [sys.executable, 'tools/test-cpu13-fusion-smoke.py'])
    run('validate-fusion-guards', [sys.executable, 'tools/test-cpu13-fusion-smoke.py', '--validate'])
    run('uvm-campaign', [sys.executable, 'tools/cpu13-resume.py', '--group', 'uvm', '--jobs', '1',
                         '--workers', '4', '--timeout-seconds', '7200'])
    run('coverage', ['make', 'coverage', 'CPU=13'])
    run('report', ['make', 'report', 'CPU=13'])
    run('validate-final-fusion-guards', [sys.executable, 'tools/test-cpu13-fusion-smoke.py', '--validate'])
    source = BUILD/'coverage-report.json'
    target = ROOT/'cores/cpu13/verification/evidence/coverage-report.json'
    shutil.copy2(source, target)
    if digest(source) != digest(target):
        raise RuntimeError('Published coverage report does not match the validated build report')
    run('write-finish', [sys.executable, str(NAMESPACE), 'write-finish'])
    run('graduation', [sys.executable, str(NAMESPACE), 'graduation'])
    run('curriculum-check', ['make', 'curriculum-check'])
    state.update(status='pass', completed_at=now())
    save()
    print('CPU13_CURRENT_CAMPAIGN_COMPLETION_PASS', flush=True)
except BaseException as error:
    state.update(status='failed', completed_at=now(), error=str(error))
    save()
    print('CPU13_CURRENT_CAMPAIGN_COMPLETION_FAIL', str(error), flush=True)
    raise
