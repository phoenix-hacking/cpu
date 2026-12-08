#!/usr/bin/env python3
"""Package completed CPU13 execution receipts; never execute qualification work.

Run only after current-campaign-completion.json records a full pass. Reads and
hashes existing files, then creates one new build-directory audit draft. It never
changes source/evidence files, invokes tools, or overwrites an existing bundle.
The known failed graduation attempt must be preserved separately from the nine
successful continuation steps; its output never supplies a passing gate receipt.
"""
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import re
import sys

BUILD = Path(__file__).resolve().parent
ROOT = BUILD.parents[1]
ENV = Path('/workspace/scratch/bcbacc1a0112/cpu13-original-env')
OUT = BUILD/'final-qualification-audit-draft'
PUBLISH = 'cores/cpu13/verification/evidence/qualification-run'
EXPECTED = ('fusion-guards', 'validate-fusion-guards', 'uvm-campaign', 'coverage',
            'report', 'validate-final-fusion-guards', 'write-finish', 'graduation',
            'curriculum-check')
MAX_FILE = 2 * 1024 * 1024
MAX_BUNDLE = 4 * 1024 * 1024


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def sha_bytes(data):
    return hashlib.sha256(data).hexdigest()


def load(path):
    value = json.loads(path.read_bytes())
    require(isinstance(value, dict), 'Expected JSON object: '+str(path))
    return value


def stamp(value):
    parsed = datetime.fromisoformat(value)
    require(parsed.tzinfo is not None, 'Timestamp has no timezone')
    return parsed


def local(name):
    path = Path(name)
    if not path.is_absolute():
        path = ROOT/path
    path = path.resolve()
    require(path.is_relative_to(ROOT) and path.is_file(), 'Missing/escaping repository file: '+name)
    return path


def check_sources(record):
    sources = record.get('source_hashes')
    require(isinstance(sources, dict) and sources, 'Missing certificate source hashes')
    for name, expected in sources.items():
        require(sha(local(name)) == expected, 'Certificate source changed: '+name)


def check_log_refs(value, checked):
    if isinstance(value, dict):
        if 'log' in value and 'log_sha256' in value:
            path = local(value['log'])
            require(sha(path) == value['log_sha256'], 'Referenced log changed: '+str(path))
            checked[str(path)] = value['log_sha256']
        for child in value.values():
            check_log_refs(child, checked)
    elif isinstance(value, list):
        for child in value:
            check_log_refs(child, checked)


def main():
    require(len(sys.argv) == 1, 'This helper takes no arguments')
    require(BUILD == ROOT/'build/cpu13', 'Run the helper from its build/cpu13 location')
    state_path = BUILD/'current-campaign-completion.json'
    state_bytes = state_path.read_bytes()
    state = json.loads(state_bytes)
    require(state.get('status') == 'pass', 'Current campaign has not recorded a full pass')
    require(not OUT.exists(), 'Refusing to overwrite existing audit draft: '+str(OUT))
    steps = state.get('steps', [])
    require([r.get('name') for r in steps] == list(EXPECTED), 'Incomplete or changed continuation step inventory')
    python = steps[0]['command'][0]
    require(Path(python).is_absolute() and Path(python).name == 'python3', 'Unexpected continuation interpreter')
    commands = {
        'fusion-guards': [python, 'tools/test-cpu13-fusion-smoke.py'],
        'validate-fusion-guards': [python, 'tools/test-cpu13-fusion-smoke.py', '--validate'],
        'uvm-campaign': [python, 'tools/cpu13-resume.py', '--group', 'uvm', '--jobs', '1', '--workers', '4', '--timeout-seconds', '7200'],
        'coverage': ['make', 'coverage', 'CPU=13'],
        'report': ['make', 'report', 'CPU=13'],
        'validate-final-fusion-guards': [python, 'tools/test-cpu13-fusion-smoke.py', '--validate'],
        'write-finish': [python, str(ENV/'namespace.py'), 'write-finish'],
        'graduation': [python, str(ENV/'namespace.py'), 'graduation'],
        'curriculum-check': ['make', 'curriculum-check'],
    }
    files, origins, checked_logs = {}, {}, {}

    def capture(name, path, role):
        require(name not in files, 'Duplicate packaged path: '+name)
        require(path.is_file() and path.stat().st_size <= MAX_FILE, 'Missing/oversized audit input: '+str(path))
        data = path.read_bytes()
        sensitive = rb'(?:ghp_|github_pat_)[A-Za-z0-9_]{20,}|https?://[^\s"\'<>]*[?&](?:sig|X-Amz-Signature|X-Goog-Signature)=[A-Za-z0-9%+/_=-]{16,}'
        require(not re.search(sensitive, data, re.I), 'Credential/signed URL value in '+str(path))
        files[name] = data
        origins[name] = {'original_path': str(path), 'role': role, 'bytes': len(data), 'sha256': sha_bytes(data)}

    previous = stamp(state['started_at'])
    for row in steps:
        name = row['name']
        require(row.get('exit_code') == 0 and row['command'] == commands[name], 'Missing pass or changed command: '+name)
        require(previous <= stamp(row['started_at']) <= stamp(row['completed_at']) <= stamp(state['completed_at']), 'Invalid step timing: '+name)
        previous = stamp(row['completed_at'])
        require(Path(row['log']) == BUILD/('completion-'+name+'.log'), 'Unexpected step log path: '+name)
        check_log_refs(row, checked_logs)
        capture('logs/'+Path(row['log']).name, Path(row['log']), 'Original '+name+' continuation output')
    require(state.get('build_preservation', {}).get('status') == 'pass', 'Build preservation was not accepted')
    require(len(state.get('smoke_controls', {})) == 8 and sum(map(len, state['smoke_controls'].values())) == 16, 'Missing eight smoke controls / sixteen programs')
    require((BUILD/'fusion-smoke-aligned-campaign.exit').read_text().strip() == '0', 'Aligned smoke exit is not zero')
    require(load(BUILD/'uvm-build-preservation.json') == state['build_preservation'], 'Build preservation receipt differs from continuation')
    capture('current-campaign-completion.json', state_path, 'Original full-pass continuation state')
    for name in ('fusion-smoke-aligned-campaign.log', 'fusion-smoke-aligned-campaign.exit', 'uvm-build-preservation.json'):
        capture('logs/'+name, BUILD/name, 'Original aligned smoke/build-preservation record')
    capture('complete-current-campaign.py', BUILD/'complete-current-campaign.py', 'Continuation source snapshot at packaging')
    capture('namespace.py', ENV/'namespace.py', 'Reviewed namespace launcher snapshot')
    capture('package-final-qualification-audit.py', Path(__file__), 'Packaging helper source snapshot')

    failed_attempts = state.get('failed_attempts')
    resumption = state.get('resumption')
    require(isinstance(failed_attempts, list) and len(failed_attempts) == 1 and
            isinstance(resumption, dict), 'Missing exact failed-graduation history and resumption record')
    failed = failed_attempts[0]
    require(failed.get('name') == 'graduation' and
            failed.get('reason') == 'coverage-audit CPU13 dispatch unsupported',
            'Unexpected failed attempt or retry reason')
    history = BUILD/'qualification-retry-history/attempt-01'
    original_receipt = Path(failed['original_namespace_receipt'])
    original_log = Path(failed['original_namespace_log'])
    require(original_receipt.parent == ENV/'logs' and
            original_receipt.name.endswith('-graduation.json') and
            original_log == original_receipt.with_suffix('.log'),
            'Unexpected original failed namespace receipt/log paths')
    history_paths = {
        'archived_state': history/'current-campaign-completion.json',
        'archived_log': history/'completion-graduation.log',
        'namespace_receipt': history/original_receipt.name,
        'namespace_log': history/original_log.name,
    }
    for key, path in history_paths.items():
        require(Path(failed[key]) == path and local(failed[key]) == path,
                'Unexpected retry-history path: '+key)
        require(sha(path) == failed[key+'_sha256'], 'Archived failed-attempt bytes changed: '+key)
    prior = load(history_paths['archived_state'])
    prior_steps = prior.get('steps', [])
    require(prior.get('status') == 'failed' and
            prior.get('error') == 'graduation failed; no subsequent step executed' and
            [row.get('name') for row in prior_steps] == list(EXPECTED[:8]),
            'Archived state is not the original incomplete graduation attempt')
    require(prior_steps[:7] == steps[:7] and prior_steps[7] == failed['original_step'],
            'Retry changed the original seven successful steps or failed graduation row')
    require(prior['started_at'] == state['started_at'] and
            prior['build_preservation'] == state['build_preservation'] and
            prior['smoke_controls'] == state['smoke_controls'],
            'Retry changed the original campaign or preserved build/smoke identities')
    old_step = failed['original_step']
    require(old_step.get('exit_code') == 2 and old_step['command'] == commands['graduation'] and
            Path(old_step['log']) == BUILD/'completion-graduation.log' and
            old_step['log_sha256'] == failed['archived_log_sha256'],
            'Original graduation failure identity differs from its archived output')
    require(stamp(steps[6]['completed_at']) <= stamp(old_step['started_at']) <=
            stamp(old_step['completed_at']) <= stamp(prior['completed_at']),
            'Invalid original failed-graduation timing')
    require(resumption.get('prior_state_sha256') == failed['archived_state_sha256'] and
            stamp(prior['completed_at']) <= stamp(resumption['started_at']) <= stamp(steps[7]['started_at']) and
            stamp(prior['completed_at']) <= stamp(failed['preserved_at']) <= stamp(steps[7]['started_at']),
            'Retry does not follow and bind the preserved failed state')
    require(Path(resumption['helper']) == BUILD/'resume-final-gates.py' and
            sha(local(resumption['helper'])) == resumption['helper_sha256'],
            'Resumption helper identity changed')
    require(resumption.get('coverage_audit_source') == 'tools/coverage-audit.py' and
            sha(local(resumption['coverage_audit_source'])) == resumption['coverage_audit_sha256'] and
            resumption.get('namespace_launcher_sha256') == sha(ENV/'namespace.py'),
            'Retry coverage-audit source or namespace launcher changed')
    failed_receipt = load(history_paths['namespace_receipt'])
    require(sha(original_receipt) == failed['namespace_receipt_sha256'] and
            sha(original_log) == failed['namespace_log_sha256'],
            'Original failed namespace receipt/log differs from its untouched archive')
    require(failed_receipt.get('kind') == 'original_formal_environment_revalidation' and
            failed_receipt.get('action') == 'graduation' and failed_receipt.get('exit_code') == 2 and
            failed_receipt.get('tool_files_checked') == 29 and
            failed_receipt['launcher_sha256'] == resumption['namespace_launcher_sha256'],
            'Archived namespace receipt does not record the original graduation failure')
    require(Path(failed_receipt['log']) == original_log and
            failed_receipt['log_sha256'] == failed['namespace_log_sha256'] and
            stamp(old_step['started_at']) <= stamp(failed_receipt['started_utc']) <=
            stamp(failed_receipt['finished_utc']) <= stamp(old_step['completed_at']),
            'Archived failed namespace receipt has inconsistent output or timing')
    failed_command = failed_receipt['command']
    require(failed_command.count('--') == 1 and
            failed_command[failed_command.index('--')+1:] == ['/usr/bin/make', 'graduation', 'CPU=13'],
            'Archived failure was not the original namespace graduation command')
    failed_output = history_paths['namespace_log'].read_bytes()
    failed_lines = failed_output.decode().splitlines()
    archived_output = history_paths['archived_log'].read_bytes()
    require(failed_lines.count('FAIL: unsupported build CPU or verification tier') == 1 and
            'python3 tools/coverage-audit.py --cpu 13 --require-closed' in failed_lines and
            failed_output in archived_output and
            archived_output.decode().splitlines().count('CPU13_REVALIDATION_END graduation exit=2') == 1,
            'Original failed coverage-audit signature/output is absent or changed')
    for key, path in history_paths.items():
        packaged = 'history/attempt-01/' + ('namespace/' if key.startswith('namespace_') else '') + path.name
        capture(packaged, path, 'Untouched failed graduation '+key+'; never accepted as a passing gate')
        require(origins[packaged]['sha256'] == failed[key+'_sha256'],
                'Failed-attempt archive changed while packaging: '+key)
    checked_logs[str(history_paths['archived_log'])] = failed['archived_log_sha256']
    checked_logs[str(history_paths['namespace_log'])] = failed['namespace_log_sha256']
    capture('resume-final-gates.py', local(resumption['helper']), 'Exact helper used to resume only the final gates')
    capture('sources/coverage-audit.py', local(resumption['coverage_audit_source']),
            'Coverage-audit source at retry; separately recorded, not an original simulation/formal source input')
    require(origins['resume-final-gates.py']['sha256'] == resumption['helper_sha256'] and
            origins['sources/coverage-audit.py']['sha256'] == resumption['coverage_audit_sha256'],
            'Retry source snapshot changed while packaging')

    dispatch_path = BUILD/'coverage-audit-dispatch-fix.json'
    dispatch_log = BUILD/'coverage-audit-dispatch-fix.log'
    dispatch_sha256 = 'bd89558a9ff5d12ef25adba7fedff5b1c8bfc31a9d7d2c82dbb6d0017b59ac70'
    dispatch_log_sha256 = '775f7712d6e29a8fd97e3b4f02216ea0370677ac8d0a5b4909abc69ac92a4a8c'
    require(sha(dispatch_path) == dispatch_sha256, 'Original dispatch-fix receipt changed')
    dispatch = load(dispatch_path)
    require(dispatch.get('schema_version') == 1 and dispatch.get('cpu') == 13 and
            dispatch.get('kind') == 'coverage_audit_dispatch_revalidation' and
            dispatch.get('status') == 'pass' and type(dispatch.get('observed_exit_code')) is int and
            dispatch['observed_exit_code'] == 0,
            'Dispatch-fix receipt lacks the actual accepted audit exit')
    require(dispatch.get('command') == ['python3', 'tools/coverage-audit.py', '--cpu', '13', '--require-closed'] and
            dispatch.get('working_directory') == str(ROOT) and
            dispatch.get('environment_override') == {'PYTHONDONTWRITEBYTECODE': '1'} and
            dispatch.get('log') == 'build/cpu13/coverage-audit-dispatch-fix.log' and
            dispatch.get('log_sha256') == dispatch_log_sha256 and sha(dispatch_log) == dispatch_log_sha256,
            'Dispatch-fix command, execution context or actual output identity differs')
    require(dispatch.get('output') == dispatch_log.read_text() ==
            'CPU13: 12 checked, 0 open, 1 inapplicable; 12 mandatory scenarios\n',
            'Dispatch-fix receipt output differs from its standalone audit log')
    require(set(dispatch.get('source_hashes', {})) == {
                'tools/coverage-audit.py', 'tools/test-coverage-audit.py',
                'tools/cpu13_evidence.py', 'tools/evidence.py'},
            'Dispatch-fix receipt does not bind the exact four current sources')
    check_sources(dispatch)
    require(dispatch['source_hashes']['tools/coverage-audit.py'] == resumption['coverage_audit_sha256'],
            'Dispatch-fix audit source differs from the final-gate resumption')
    regression = dispatch.get('focused_regression', {})
    require(regression.get('command') == ['python3', 'tools/test-coverage-audit.py'] and
            regression.get('environment_override') == {'PYTHONDONTWRITEBYTECODE': '1'} and
            type(regression.get('observed_exit_code')) is int and regression['observed_exit_code'] == 0 and
            regression.get('tool_captured_stdout') ==
                'PASS requirement gate: 18 adversarial schema/evidence cases\n',
            'Dispatch-fix receipt lacks the exact observed eighteen-case regression result')
    require('log' not in regression and 'log_sha256' not in regression,
            'Tool-captured regression stdout must not be presented as a standalone log')
    capture('logs/coverage-audit-dispatch-fix.json', dispatch_path,
            'Original dispatch-fix receipt, including regression stdout captured by the execution tool')
    capture('logs/coverage-audit-dispatch-fix.log', dispatch_log,
            'Original standalone CPU13 coverage-audit output; not a regression-test log')
    capture('sources/test-coverage-audit.py', local('tools/test-coverage-audit.py'),
            'Current focused regression source bound by the dispatch-fix receipt')
    require(origins['logs/coverage-audit-dispatch-fix.json']['sha256'] == dispatch_sha256 and
            origins['logs/coverage-audit-dispatch-fix.log']['sha256'] == dispatch_log_sha256 and
            origins['sources/test-coverage-audit.py']['sha256'] ==
                dispatch['source_hashes']['tools/test-coverage-audit.py'],
            'Dispatch-fix receipt, log or regression source changed while packaging')
    checked_logs[str(dispatch_log)] = dispatch_log_sha256

    receipt_actions = []
    for row in (r for r in steps if r['name'] in ('write-finish', 'graduation')):
        action = row['name']
        candidates = []
        for path in sorted((ENV/'logs').glob('*-'+action+'.json')):
            item = load(path)
            if item.get('action') == action and stamp(row['started_at']) <= stamp(item['started_utc']) <= stamp(item['finished_utc']) <= stamp(row['completed_at']):
                candidates.append((path, item))
        require(len(candidates) == 1, 'Expected one exact namespace receipt within '+action+' step')
        path, item = candidates[0]
        require(item.get('kind') == 'original_formal_environment_revalidation' and item.get('tool_files_checked') == 29, 'Unexpected namespace receipt kind/tool inventory')
        require(item.get('exit_code') == 0 and item['launcher_sha256'] == sha(ENV/'namespace.py'), 'Namespace failed or launcher changed: '+action)
        log = Path(item['log'])
        require(log.parent == ENV/'logs' and sha(log) == item['log_sha256'], 'Namespace output changed: '+action)
        checked_logs[str(log)] = item['log_sha256']
        command = item['command']
        expected_tail = (['/opt/hostedtoolcache/Python/3.12.16/x64/bin/python3',
                          'tools/finish-cpu13.py', '--write', '--bind'] if action == 'write-finish'
                         else ['/usr/bin/make', 'graduation', 'CPU=13'])
        require(command.count('--') == 1 and command[command.index('--')+1:] == expected_tail, 'Changed original namespace gate command: '+action)
        require(log.read_bytes() in files['logs/'+Path(row['log']).name], 'Namespace output not present in its continuation log')
        capture('namespace/'+path.name, path, 'Exact accepted '+action+' namespace receipt')
        capture('namespace/'+log.name, log, 'Exact accepted '+action+' namespace output')
        receipt_actions.append(item)
    require(receipt_actions[0]['original_proof'] == receipt_actions[1]['original_proof'], 'Namespace receipts disagree on original formal provenance')
    require(failed_receipt['original_proof'] == receipt_actions[0]['original_proof'],
            'Failed and accepted graduation receipts disagree on original formal provenance')

    folder = ROOT/'cores/cpu13/verification'
    gate_path = folder/'evidence/graduation.json'
    gate, guard, formal = (load(p) for p in (gate_path, folder/'evidence/fusion-smoke-guards.json', folder/'formal/evidence.json'))
    require(all('tools/coverage-audit.py' not in record['source_hashes']
                for record in (gate, guard, formal)),
            'Coverage-audit source is bound by a certificate; cannot describe its snapshot as separate/unbound')
    manifest, cases, ledger = (load(p) for p in (folder/'sources.json', folder/'formal/cases.json', folder/'requirements.json'))
    runs = manifest['runs']
    positives = sum(not (r.get('fatal_id') or r.get('standalone_fatal')) for r in runs)
    expected_counts = {'canonical_outcomes': len(runs), 'positive_runs': positives, 'checker_negatives': len(runs)-positives, 'safety_cases': len(cases['cases']), 'reached_covers': sum(c['covers'] for c in cases['cases'])}
    require(gate.get('cpu') == 13 and gate.get('status') == 'pass' and not gate.get('unhit') and gate['hit'] == gate['defined'], 'Final graduation certificate is not complete')
    require(all(gate.get(k) == v for k, v in expected_counts.items()), 'Final graduation totals differ from declared inventory')
    require(expected_counts['safety_cases'] == 14 and expected_counts['reached_covers'] == 84, 'Original formal inventory changed')
    require(guard.get('status') == 'pass' and (guard.get('positive_runs'), guard.get('positive_programs'), guard.get('expected_guard_failures')) == (8, 16, 8), 'Final supplemental guard certificate incomplete')
    require(formal.get('status') == 'pass' and sha(folder/'formal/evidence.json') == receipt_actions[0]['original_proof']['certificate_sha256'], 'Original formal certificate identity changed')
    require(all(r['current_formal_source_hashes'] == formal['source_hashes'] for r in receipt_actions), 'Namespace receipts do not bind the original formal sources')
    require(failed_receipt['current_formal_source_hashes'] == formal['source_hashes'],
            'Failed graduation receipt does not preserve the same original formal source identities')
    require(gate.get('fusion_smoke_programs') == 16 and gate.get('fusion_guard_negatives') == 8, 'Graduation omits per-program fusion guards')
    check_sources(gate)
    check_sources(guard)
    check_log_refs(guard, checked_logs)
    for receipt in receipt_actions:
        lines = Path(receipt['log']).read_text().splitlines()
        observed = [dict((k, int(v)) for k, v in (field.split('=') for field in line.split()[1:])) for line in lines if line.startswith('CPU13_GRADUATION_PASS ')]
        require(observed == [expected_counts], 'Namespace output lacks exact accepted graduation totals')
    require([r['id'] for r in ledger['requirements']] == [f'CPU13-V{i:03d}' for i in range(1, 13)]+['CPU13-G001'], 'Requirement inventory changed')
    require(all(r['status'] == ('not_applicable' if r['id'] == 'CPU13-V008' else 'checked') and not r.get('open') for r in ledger['requirements']), 'Requirement ledger remains open')
    coverage_path = folder/'evidence/coverage-report.json'
    require(sha(coverage_path) == sha(BUILD/'coverage-report.json') and load(coverage_path).get('status') == 'pass', 'Published coverage report differs from accepted report')
    canonical = load(folder/'evidence/canonical-campaign.json')
    require(canonical.get('status') == 'pass' and canonical['defined'] == len(runs) and canonical['hit'] == len(runs) and not canonical['unhit'], 'Canonical certificate incomplete')
    require(sha(local(canonical['summary'])) == canonical['summary_sha256'], 'Accepted campaign summary changed')
    capture('certificates/graduation.json', gate_path, 'Exact final graduation certificate')
    capture('certificates/fusion-smoke-guards.json', folder/'evidence/fusion-smoke-guards.json', 'Exact final supplemental guard certificate')

    referenced = {str(p.relative_to(ROOT)) for p in (gate_path, coverage_path, folder/'requirements.json', folder/'formal/evidence.json', folder/'evidence/fusion-smoke-guards.json', folder/'evidence/canonical-campaign.json')}
    referenced.update(name for name in gate['cells'] if name.endswith('.json'))
    referenced.update(e['path'] for r in ledger['requirements'] for e in r.get('evidence', []) if e.get('kind') == 'coverage')
    certificates = [{'path': name, 'bytes': local(name).stat().st_size, 'sha256': sha(local(name))} for name in sorted(referenced)]
    require(state_path.read_bytes() == state_bytes, 'Continuation state changed during packaging checks')
    report = {'schema_version': 1, 'kind': 'completed_qualification_execution_audit', 'cpu': 13,
        'packaged_utc': datetime.now(timezone.utc).isoformat(), 'scope': 'Byte-preserving receipt packaging; no qualification, simulation, proof, coverage merge or test execution.',
        'proposed_publication_directory': PUBLISH, 'original_formal_proof': receipt_actions[0]['original_proof'],
        'accepted_counts': expected_counts, 'accepted_steps': steps, 'referenced_log_hashes_checked': checked_logs,
        'failed_attempts': failed_attempts, 'resumption': resumption,
        'dispatch_fix_evidence': {'receipt': 'logs/coverage-audit-dispatch-fix.json',
            'audit_log': 'logs/coverage-audit-dispatch-fix.log',
            'test_source': 'sources/test-coverage-audit.py',
            'regression_stdout': 'Original receipt field focused_regression.tool_captured_stdout; no standalone regression log.'},
        'final_certificate_paths': certificates, 'files': [{'path': name, 'proposed_destination': PUBLISH+'/'+name, **origins[name]} for name in sorted(files)],
        'packaging_helper_sha256': sha(Path(__file__)), 'limitations': ['Relies on genuine recorded original gate executions; does not independently repeat their full semantic validation.', 'Final aggregate certificate hashes are captured at packaging time; the original namespace receipts bind their execution logs, commands and formal environment rather than every aggregate output byte.', 'The failed graduation attempt is retained as a failure; only the later completed graduation and curriculum check supply accepted final-step receipts.', 'The coverage-audit source snapshot is bound separately by the resumption record, not represented as an original simulation/formal source input.', 'Large certificates remain at their recorded repository paths and are bound by hashes; raw per-run products are not bundled.', 'Final namespace receipt names and absolute commands are preserved, not made portable by editing.']}
    readme = '# CPU13 final qualification execution receipts\n\nThis bundle preserves the accepted execution records for the completed CPU13 campaign. Packaging ran only after all nine continuation steps exited zero and the current campaign recorded `status=pass`. The manifest records original paths, exact commands, actual exits, timestamps, hashes, final certificate locations and proposed publication paths.\n\nThe `namespace/` files are the exact accepted `write-finish` and `graduation` receipts and logs. Their commands executed the original `tools/finish-cpu13.py --write --bind` and `make graduation CPU=13`. The continuation, campaign, coverage, report, guard and curriculum-check logs retain their original bytes. Compact final graduation and supplemental guard certificates are copied under `certificates/`; larger certificates remain at the paths and SHA256 values listed in `manifest.json`.\n\nThe formal results are the original GitHub run 47898076010 proof, revalidated in its genuine matching Python/tool/path environment. This campaign did not run a new hardware proof. The separate `../formal-revalidation/README.md` audit explains that provenance and its finite 14-case / 84-cover scope. Graduation closes the declared finite curriculum obligations; it does not claim general or unbounded verification closure.\n\nRun `sha256sum -c SHA256SUMS` in this directory to check every packaged file. This is a compact execution audit, not a self-contained simulator or proof archive: binaries, raw coverage databases, runtime installations, duplicated proof models and the full raw per-run corpus are excluded. Source snapshots are retained for audit; do not execute them from this bundle expecting the private environment to be reconstructed.\n'
    readme += '\n## Preserved failed attempt and final-gate retry\n\nThe first `make graduation CPU=13` attempt exited 2 at the coverage audit with `FAIL: unsupported build CPU or verification tier`. Its earlier `CPU13_GRADUATION_PASS` line did not make the complete command pass. The untouched failed state, continuation log, namespace receipt and namespace log are retained under `history/attempt-01/` and remain classified as a failure.\n\nThe successful resumed state retains the original first seven step records exactly, then records a newly executed successful graduation and curriculum check. `resume-final-gates.py` is the helper source bound by the resumption record. `sources/coverage-audit.py` is the separately hashed coverage-audit source used for that retry; it is not presented as an original simulation/formal source input. The manifest preserves the failed-attempt archive linkage, resumption timestamps and source identities without rewriting the original receipts.\n'
    readme += '\nThe exact dispatch-fix receipt and standalone coverage-audit output are preserved as `logs/coverage-audit-dispatch-fix.json` and `.log`, with all four recorded source hashes checked against current files and the audit hash matched to the resumption. The receipt separately records the observed zero exit and execution-tool-captured stdout from the eighteen-case focused regression; no standalone regression log is manufactured. Its test source is preserved as `sources/test-coverage-audit.py`.\n'
    files['README.md'] = readme.encode()
    report['files'].append({'path': 'README.md', 'proposed_destination': PUBLISH+'/README.md', 'original_path': 'Created during receipt packaging', 'role': 'Audit index and scope', 'bytes': len(files['README.md']), 'sha256': sha_bytes(files['README.md'])})
    files['manifest.json'] = (json.dumps(report, indent=2, sort_keys=True)+'\n').encode()
    files['SHA256SUMS'] = ''.join(sha_bytes(data)+'  '+name+'\n' for name, data in sorted(files.items())).encode()
    require(sum(map(len, files.values())) <= MAX_BUNDLE, 'Audit exceeds compact bundle limit')
    OUT.mkdir(exist_ok=False)
    for name, data in files.items():
        target = OUT/name
        target.parent.mkdir(parents=True, exist_ok=True)
        with target.open('xb') as stream:
            stream.write(data)
        require(sha(target) == sha_bytes(data), 'Copied audit bytes differ: '+name)
    print(json.dumps({'directory': str(OUT), 'files': len(files), 'bytes': sum(map(len, files.values())), 'manifest_sha256': sha(OUT/'manifest.json'), 'sha256sums_sha256': sha(OUT/'SHA256SUMS')}, indent=2))


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, KeyError, TypeError) as error:
        print('REFUSE CPU13 audit packaging: '+str(error), file=sys.stderr)
        raise SystemExit(1)
