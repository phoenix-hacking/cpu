#!/usr/bin/env python3
"""Revalidate genuine CPU13 artifacts in their recorded tool/path environment.

This launcher does not transform proof metadata or run a hardware proof. The
original repository validators remain the acceptance authority. Only write-finish
exposes repository outputs writable; every action keeps sources and tools read-only.
"""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import shlex
import subprocess

BASE = Path(__file__).resolve().parent
REPO = Path('/workspace/scratch/670450e651b9/cpu13-development')
RECORDED_ROOT = Path('/home/runner/work/cpu/cpu')
PYTHON = '/opt/hostedtoolcache/Python/3.12.16/x64/bin/python3'
FORMAL = Path('cores/cpu13/verification/formal')
CERTIFICATE_SHA256 = '84cb6f1e6e21445a0608435816ae61e21e015c55031536bd757f27bbed485e61'
ARCHIVE = BASE.parent/'cpu13-formal-artifact/formal.zip'
ARCHIVE_SHA256 = '20e97e3466acf24963107bd805312a81b4abe3255452564c53d414e7e2ba4813'
PROVENANCE = {
    'repository': 'phoenix-hacking/cpu',
    'workflow_run_id': 47898076010,
    'job_id': 146905937922,
    'artifact_id': 16098971733,
    'commit': 'dc5e12b21c01aa01a37cae22d5a92645c276796c',
    'artifact_sha256': ARCHIVE_SHA256,
    'certificate_sha256': CERTIFICATE_SHA256,
    'proof_execution': 'Original GitHub workflow; this launcher only revalidates it.',
}


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def preflight(action: str) -> dict:
    certificate = BASE/'source-formal/evidence.json'
    if digest(certificate) != CERTIFICATE_SHA256 or digest(ARCHIVE) != ARCHIVE_SHA256:
        raise ValueError('Original artifact/certificate bytes changed')
    data = json.loads(certificate.read_text())
    for name, expected in data['source_hashes'].items():
        if digest(REPO/name) != expected:
            raise ValueError('Current formal input differs from original proof: '+name)
    for private in (BASE/'source-formal').iterdir():
        if private.is_file() and private.name != 'evidence.json':
            if private.read_bytes() != (REPO/FORMAL/private.name).read_bytes():
                raise ValueError('Private formal source differs from current checkout: '+private.name)
    for name, expected in data['tool_identity']['files'].items():
        private = BASE/'tools-formal'/Path(name).relative_to('.tools/formal')
        if digest(private) != expected:
            raise ValueError('Private formal tool differs from original proof: '+name)
    if action in ('write-finish', 'check-finish', 'graduation'):
        if digest(REPO/FORMAL/'evidence.json') != CERTIFICATE_SHA256:
            raise ValueError('Publish the original validated certificate bytes before final integration')
    return data


def invocation(action: str) -> list[str]:
    commands = {
        'identity': [PYTHON, '-c',
            "import json,sys; sys.path.insert(0,'cores/cpu13/verification/formal'); "
            "import run; expected=json.loads(run.REPORT.read_text())['tool_identity']; "
            "actual=run.tool_identity(run.environment()); assert actual==expected; "
            "print('CPU13_TOOL_IDENTITY_PASS files='+str(len(actual['files']))); "
            "print(actual['python']); print(actual['yosys']); print(actual['solver'])"],
        'validate-formal': [PYTHON, str(FORMAL/'run.py'), '--validate'],
        'test-formal': [PYTHON, str(FORMAL/'test_runner.py')],
        'canonical': [PYTHON, '-c',
            "import sys; sys.path.insert(0,'tools'); import cpu13 as a; "
            "import cpu13_qualification as q; "
            "r,s,t=q.validate_canonical(13,a.read_manifest(13),'fast-seed-1-f1c1'); "
            "print('CPU13_CANONICAL_PASS '+r['name']+' result='+r['result']+"
            "' sources='+str(len(s))+' log_sha256='+r['log_sha256'])"],
        'write-finish': [PYTHON, 'tools/finish-cpu13.py', '--write', '--bind'],
        'check-finish': [PYTHON, 'tools/finish-cpu13.py'],
        'graduation': ['/usr/bin/make', 'graduation', 'CPU=13'],
    }
    command = [
        'bwrap', '--unshare-user', '--die-with-parent', '--ro-bind', '/', '/',
        '--tmpfs', '/home', '--dir', str(RECORDED_ROOT),
        '--ro-bind', '/home/agent', '/home/agent',
        '--ro-bind', str(REPO), str(RECORDED_ROOT),
        '--ro-bind', str(BASE/'opt'), '/opt',
        '--ro-bind', '/opt/codex', '/opt/codex',
        '--bind', str(BASE/'tmp'), '/tmp',
        '--ro-bind', str(BASE/'tools-formal'), str(RECORDED_ROOT/'.tools/formal'),
        '--ro-bind', str(BASE/'source-formal'), str(RECORDED_ROOT/FORMAL),
        '--ro-bind', str(BASE/'proof'), str(RECORDED_ROOT/'build/cpu13/formal'),
    ]
    if action == 'write-finish':
        for relative in ('cores/cpu13/verification/evidence',
                         'cores/cpu13/verification/requirements.json'):
            command += ['--bind', str(REPO/relative), str(RECORDED_ROOT/relative)]
    command += [
        '--setenv', 'PATH', str(Path(PYTHON).parent)+':/usr/bin:/bin',
        '--setenv', 'LD_LIBRARY_PATH', str(Path(PYTHON).parent.parent/'lib'),
        '--unsetenv', 'PYTHONPATH',
        '--setenv', 'PYTHONDONTWRITEBYTECODE', '1',
        '--setenv', 'YOWASP_CACHE_DIR', '/home/agent/.cache/YoWASP',
        '--chdir', str(RECORDED_ROOT), '--', *commands[action],
    ]
    return command


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('identity', 'validate-formal', 'test-formal',
                        'canonical', 'write-finish', 'check-finish', 'graduation'))
    parser.add_argument('--describe', action='store_true', help='Print the exact command without running it')
    args = parser.parse_args()
    evidence = preflight(args.action)
    command = invocation(args.action)
    if args.describe:
        print(shlex.join(command))
        return 0
    started = datetime.now(timezone.utc)
    prefix = BASE/'logs'/f'{started:%Y%m%dT%H%M%S.%fZ}-{args.action}'
    log = Path(str(prefix)+'.log')
    print('CPU13_REVALIDATION_START '+args.action, flush=True)
    with log.open('w') as stream:
        process = subprocess.Popen(command, stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, text=True)
        for line in process.stdout:
            stream.write(line); stream.flush()
            print(line, end='', flush=True)
        status = process.wait()
    record = {
        'kind': 'original_formal_environment_revalidation',
        'original_proof': PROVENANCE,
        'action': args.action,
        'command': command,
        'started_utc': started.isoformat(),
        'finished_utc': datetime.now(timezone.utc).isoformat(),
        'exit_code': status,
        'log': str(log),
        'log_sha256': digest(log),
        'current_formal_source_hashes': evidence['source_hashes'],
        'tool_files_checked': len(evidence['tool_identity']['files']),
        'launcher_sha256': digest(Path(__file__)),
    }
    Path(str(prefix)+'.json').write_text(json.dumps(record, indent=2, sort_keys=True)+'\n')
    print('CPU13_REVALIDATION_END '+args.action+' exit='+str(status), flush=True)
    return status


if __name__ == '__main__':
    raise SystemExit(main())
