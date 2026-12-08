#!/usr/bin/env python3
"""One-shot scratch resumption of the recorded CPU13 coverage-dispatch failure.

This does not change validators, proof products, bound sources, or earlier pass
records. The failed attempt is archived before its log is reused. A passing
state requires fresh zero exits from the original graduation command and then
curriculum-check. Run only after reviewing the coverage-audit dispatch fix.
"""
from pathlib import Path
from datetime import datetime, timezone
import copy
import hashlib
import json
import os
import subprocess
import sys
import time

ROOT = Path('/workspace/scratch/670450e651b9/cpu13-development')
BUILD = ROOT / 'build/cpu13'
SELF = BUILD / 'resume-final-gates.py'
STATE = BUILD / 'current-campaign-completion.json'
HISTORY = BUILD / 'qualification-retry-history/attempt-01'
ENV = Path('/workspace/scratch/bcbacc1a0112/cpu13-original-env')
NAMESPACE = ENV / 'namespace.py'
PYTHON = '/opt/codex/runtimes/codex-primary-runtime/dependencies/python/bin/python3'
PRIOR_STATE_SHA256 = '4e23002fe5417933a2721288811d869a76c9024687fa96d24d30f4cc15916985'
LAUNCHER_SHA256 = '149fa92bfe8ed6082b2b6bc0384914db5c540bee71f1a06dc6938c0ef6ab6830'
ORIGINAL_SUPERVISOR_SHA256 = '2efbc0f779d2c43f0d497198d8cfce220e109bf9bad6dee62f028f544731735a'
FAILED_RECEIPT = ENV / 'logs/20261208T023942.468422Z-graduation.json'
FAILED_RECEIPT_SHA256 = '330506f5bb13a52ae15419120bd0acb17741e1fe0c98d8e6f5b9b55bde9ade66'
WRITE_RECEIPT = ENV / 'logs/20261208T021938.877400Z-write-finish.json'
WRITE_RECEIPT_SHA256 = '48b053a186689bd56cd66d8ff861fad99e855147f0b5f2b915bb6158203c0b62'
FAILURE = 'FAIL: unsupported build CPU or verification tier'
FINISH_PASS = ('CPU13_GRADUATION_PASS canonical_outcomes=751 positive_runs=694 '
               'checker_negatives=57 safety_cases=14 reached_covers=84')
COMMANDS = {
    'fusion-guards': [PYTHON, 'tools/test-cpu13-fusion-smoke.py'],
    'validate-fusion-guards': [PYTHON, 'tools/test-cpu13-fusion-smoke.py', '--validate'],
    'uvm-campaign': [PYTHON, 'tools/cpu13-resume.py', '--group', 'uvm', '--jobs', '1',
                     '--workers', '4', '--timeout-seconds', '7200'],
    'coverage': ['make', 'coverage', 'CPU=13'],
    'report': ['make', 'report', 'CPU=13'],
    'validate-final-fusion-guards': [PYTHON, 'tools/test-cpu13-fusion-smoke.py', '--validate'],
    'write-finish': [PYTHON, str(NAMESPACE), 'write-finish'],
    'graduation': [PYTHON, str(NAMESPACE), 'graduation'],
    'curriculum-check': ['make', 'curriculum-check'],
}
FIXED_OUTPUTS = {
    'cores/cpu13/verification/evidence/graduation.json': 'dca5bfc3d7213f3a46d7b756d777d04d6caf84abb6fbce8d7998ab6e7555ef65',
    'cores/cpu13/verification/evidence/canonical-campaign.json': 'e0851c20c0b2843217164e42093e64cea9f520bcca9745da305342cd1ba6260d',
    'cores/cpu13/verification/evidence/fusion-smoke-guards.json': 'a46f6a8c012cd6e5e76946cfd96bd97564f484b66775c103d1177fc9abd065e5',
    'cores/cpu13/verification/formal/evidence.json': '84cb6f1e6e21445a0608435816ae61e21e015c55031536bd757f27bbed485e61',
    'cores/cpu13/verification/requirements.json': 'b5378fc71cb3ea5211fbcf066baf661adc3071f0aca4989c91b259a521a8b50a',
    'build/cpu13/results/summary.json': 'd35a50a5932c0d53d63d529963f3674e39fe5b813f5ac6d66b495441d868592a',
    'build/cpu13/coverage-report.json': '3fbf3303cca65c148ace3cbba4f0f3951025f6d0c319e592673c9542125fd395',
    'cores/cpu13/verification/evidence/coverage-report.json': '3fbf3303cca65c148ace3cbba4f0f3951025f6d0c319e592673c9542125fd395',
}


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def digest(path):
    with Path(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def regular(path):
    path = Path(path)
    require(path.is_file() and not path.is_symlink() and path.resolve() == path,
            'Expected a regular file at its recorded path: ' + str(path))
    return path


def now():
    return datetime.now(timezone.utc).isoformat()


def instant(value):
    result = datetime.fromisoformat(value)
    require(result.tzinfo is not None, 'Timestamp lacks a timezone')
    return result


def current_sources(source_hashes):
    require(len(source_hashes) == 141, 'Unexpected G001 source inventory')
    require('tools/coverage-audit.py' not in source_hashes,
            'Coverage dispatch is unexpectedly bound by G001')
    for name, expected in source_hashes.items():
        path = ROOT / name
        require(not Path(name).is_absolute() and path.resolve().is_relative_to(ROOT),
                'Source path escaped the repository: ' + name)
        require(digest(regular(path)) == expected, 'Bound source changed: ' + name)


def check_fixed_outputs():
    for name, expected in FIXED_OUTPUTS.items():
        require(digest(regular(ROOT / name)) == expected, 'Accepted output changed: ' + name)


def receipt(path, expected_hash, step, expected_exit):
    require(digest(regular(path)) == expected_hash, 'Namespace receipt changed')
    record = json.loads(path.read_text())
    require(record['kind'] == 'original_formal_environment_revalidation' and
            record['action'] == step['name'] and record['tool_files_checked'] == 29 and
            type(record['exit_code']) is int and record['exit_code'] == expected_exit and
            record['launcher_sha256'] == LAUNCHER_SHA256, 'Namespace receipt identity differs')
    require(instant(step['started_at']) <= instant(record['started_utc']) <=
            instant(record['finished_utc']) <= instant(step['completed_at']),
            'Namespace receipt is outside its original step')
    command = record['command']
    tail = (['/usr/bin/make', 'graduation', 'CPU=13'] if step['name'] == 'graduation' else
            ['/opt/hostedtoolcache/Python/3.12.16/x64/bin/python3',
             'tools/finish-cpu13.py', '--write', '--bind'])
    require(command.count('--') == 1 and command[command.index('--') + 1:] == tail,
            'Namespace gate command differs')
    log = Path(record['log'])
    require(log == path.with_suffix('.log'), 'Namespace log path differs')
    require(digest(regular(log)) == record['log_sha256'], 'Namespace log changed')
    require(log.read_bytes() in Path(step['log']).read_bytes(),
            'Namespace output is absent from the original continuation log')
    formal = json.loads((ROOT / 'cores/cpu13/verification/formal/evidence.json').read_text())
    require(record['current_formal_source_hashes'] == formal['source_hashes'],
            'Original receipt formal identities differ from the accepted certificate')
    require(record['original_proof']['artifact_sha256'] ==
            '20e97e3466acf24963107bd805312a81b4abe3255452564c53d414e7e2ba4813' and
            record['original_proof']['certificate_sha256'] ==
            FIXED_OUTPUTS['cores/cpu13/verification/formal/evidence.json'],
            'Original proof provenance differs')
    return record, log


def preflight():
    require(len(sys.argv) == 1 and Path(__file__).resolve() == SELF,
            'Use this scratch helper in build/cpu13 without arguments')
    require(not HISTORY.exists() and not HISTORY.is_symlink(), 'Retry history already exists')
    require(not HISTORY.parent.is_symlink() and HISTORY.parent.resolve() == HISTORY.parent,
            'Retry history parent is redirected')
    state_bytes = regular(STATE).read_bytes()
    require(hashlib.sha256(state_bytes).hexdigest() == PRIOR_STATE_SHA256,
            'Only the exact recorded failed continuation may be resumed')
    state = json.loads(state_bytes)
    require(state['status'] == 'failed' and
            state['error'] == 'graduation failed; no subsequent step executed' and
            'failed_attempts' not in state and 'resumption' not in state,
            'State is not the known first graduation failure')
    require(len(state['steps']) == 8, 'Unexpected prior step count')
    previous = instant(state['started_at'])
    for index, (name, command) in enumerate(list(COMMANDS.items())[:8]):
        row = state['steps'][index]
        log = BUILD / ('completion-' + name + '.log')
        require(row['name'] == name and row['command'] == command and row['log'] == str(log),
                'Original step command/path differs: ' + name)
        require(type(row['exit_code']) is int and row['exit_code'] == (2 if index == 7 else 0),
                'Original step result differs: ' + name)
        require(previous <= instant(row['started_at']) <= instant(row['completed_at']),
                'Original step timestamps are not ordered')
        previous = instant(row['completed_at'])
        require(digest(regular(log)) == row['log_sha256'], 'Original step log changed: ' + name)
    require(previous <= instant(state['completed_at']), 'Prior completion time differs')
    failed_text = Path(state['steps'][7]['log']).read_text()
    require(FAILURE in failed_text and FINISH_PASS in failed_text and
            'python3 tools/coverage-audit.py --cpu 13 --require-closed' in failed_text and
            'CPU13_REVALIDATION_END graduation exit=2' in failed_text,
            'Failure is not the known post-finish coverage-audit dispatch rejection')
    require(digest(regular(NAMESPACE)) == LAUNCHER_SHA256, 'Namespace launcher changed')
    require(digest(regular(BUILD / 'complete-current-campaign.py')) == ORIGINAL_SUPERVISOR_SHA256,
            'Original continuation source changed')
    check_fixed_outputs()
    gate = json.loads((ROOT / 'cores/cpu13/verification/evidence/graduation.json').read_text())
    current_sources(gate['source_hashes'])
    failed_record, failed_log = receipt(FAILED_RECEIPT, FAILED_RECEIPT_SHA256, state['steps'][7], 2)
    write_record, _ = receipt(WRITE_RECEIPT, WRITE_RECEIPT_SHA256, state['steps'][6], 0)
    require(failed_record['original_proof'] == write_record['original_proof'],
            'The two original namespace attempts refer to different proofs')
    for name, entry in state['build_preservation']['preserved'].items():
        require(Path(name).name == name, 'Unexpected preserved build filename')
        path = regular(BUILD / 'uvm' / name)
        require(digest(path) == entry['sha256'] and path.stat().st_size == entry['bytes'] and
                path.stat().st_mode & 0o777 == entry['mode'], 'Preserved build changed: ' + name)
    coverage_hash = digest(regular(ROOT / 'tools/coverage-audit.py'))
    helper_hash = digest(regular(SELF))
    return state_bytes, state, gate['source_hashes'], failed_log, coverage_hash, helper_hash


def archive(state_bytes, state, failed_namespace_log):
    # Exclusive creation is also the one-shot concurrency guard. All copies are
    # verified before any accepted state or the original failed log is changed.
    HISTORY.mkdir(parents=True, exist_ok=False)
    originals = {
        'current-campaign-completion.json': state_bytes,
        'completion-graduation.log': Path(state['steps'][7]['log']).read_bytes(),
        FAILED_RECEIPT.name: FAILED_RECEIPT.read_bytes(),
        failed_namespace_log.name: failed_namespace_log.read_bytes(),
    }
    for name, content in originals.items():
        destination = HISTORY / name
        with destination.open('xb') as stream:
            stream.write(content)
        require(destination.read_bytes() == content, 'Failed attempt archive copy differs')
    require(digest(STATE) == PRIOR_STATE_SHA256, 'State changed during archive creation')
    return {
        'name': 'graduation', 'original_step': copy.deepcopy(state['steps'][7]),
        'archived_log': str(HISTORY / 'completion-graduation.log'),
        'archived_log_sha256': state['steps'][7]['log_sha256'],
        'archived_state': str(HISTORY / 'current-campaign-completion.json'),
        'archived_state_sha256': PRIOR_STATE_SHA256,
        'namespace_receipt': str(HISTORY / FAILED_RECEIPT.name),
        'namespace_receipt_sha256': FAILED_RECEIPT_SHA256,
        'namespace_log': str(HISTORY / failed_namespace_log.name),
        'namespace_log_sha256': digest(failed_namespace_log),
        'original_namespace_receipt': str(FAILED_RECEIPT),
        'original_namespace_log': str(failed_namespace_log),
        'reason': 'coverage-audit CPU13 dispatch unsupported', 'preserved_at': now(),
    }


def save(state):
    temporary = BUILD / ('current-campaign-completion.resume-' + str(os.getpid()) + '.tmp')
    with temporary.open('x') as stream:
        stream.write(json.dumps(state, indent=2, sort_keys=True) + '\n')
        stream.flush()
        os.fsync(stream.fileno())
    temporary.replace(STATE)


def run(state, name):
    log = BUILD / ('completion-' + name + '.log')
    require(not log.is_symlink() and log.resolve() == log, 'Output log path is redirected')
    row = {'name': name, 'command': COMMANDS[name], 'started_at': now(), 'log': str(log)}
    state['status'] = 'running_' + name
    state['steps'].append(row)
    save(state)
    print('START', name, flush=True)
    started = time.monotonic()
    try:
        with log.open('w') as stream:
            result = subprocess.run(COMMANDS[name], cwd=ROOT, stdout=stream, stderr=subprocess.STDOUT)
        row['exit_code'] = result.returncode
    except BaseException as error:
        row['execution_error'] = str(error)
        raise
    finally:
        row.update(elapsed_seconds=round(time.monotonic() - started, 3), completed_at=now())
        if log.is_file():
            row['log_sha256'] = digest(log)
        save(state)
    print('END', name, 'exit=' + str(row['exit_code']), flush=True)
    print('\n'.join(log.read_text(errors='replace').splitlines()[-12:]), flush=True)
    require(row['exit_code'] == 0, name + ' failed; no subsequent step executed')


def main():
    state_bytes, state, sources, failed_log, coverage_hash, helper_hash = preflight()
    failed_attempt = archive(state_bytes, state, failed_log)
    first_seven = copy.deepcopy(state['steps'][:7])
    state['steps'] = copy.deepcopy(first_seven)
    state['failed_attempts'] = [failed_attempt]
    state['resumption'] = {
        'helper': str(SELF), 'helper_sha256': helper_hash, 'started_at': now(),
        'prior_state_sha256': PRIOR_STATE_SHA256,
        'coverage_audit_source': 'tools/coverage-audit.py', 'coverage_audit_sha256': coverage_hash,
        'namespace_launcher_sha256': LAUNCHER_SHA256,
    }
    state.pop('error')
    state.pop('completed_at')
    state['status'] = 'resuming_graduation'
    save(state)
    try:
        for name in ('graduation', 'curriculum-check'):
            require(digest(NAMESPACE) == LAUNCHER_SHA256 and digest(SELF) == helper_hash and
                    digest(ROOT / 'tools/coverage-audit.py') == coverage_hash,
                    'Launcher, resumer, or reviewed coverage dispatch changed during retry')
            current_sources(sources)
            check_fixed_outputs()
            run(state, name)
        current_sources(sources)
        check_fixed_outputs()
        require(digest(NAMESPACE) == LAUNCHER_SHA256 and digest(SELF) == helper_hash and
                digest(ROOT / 'tools/coverage-audit.py') == coverage_hash,
                'Execution inputs changed during retry')
        require(state['steps'][:7] == first_seven and len(state['steps']) == 9 and
                all(type(row.get('exit_code')) is int and row['exit_code'] == 0 for row in state['steps']),
                'A successful step was changed or a required gate did not return zero')
        state.update(status='pass', completed_at=now())
        save(state)
        print('CPU13_CURRENT_CAMPAIGN_COMPLETION_PASS', flush=True)
    except BaseException as error:
        state.update(status='failed', completed_at=now(), error=str(error))
        save(state)
        print('CPU13_CURRENT_CAMPAIGN_COMPLETION_FAIL', str(error), flush=True)
        raise


if __name__ == '__main__':
    main()
