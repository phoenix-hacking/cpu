#!/usr/bin/env python3
"""Run the CPU7 architectural campaign with a clean and a wrong RTL predictor.

The isolated mutant changes only the predicted next PC. Both real CPU binaries
must pass the unchanged independent SystemVerilog architectural, coherent-byte
and ownership checkers. Exact per-hart retirement streams, architectural state
and coherent memory must agree for all 36 cases. Python only builds, runs and
compares transcripts; it does not implement a CPU or prediction reference model.
"""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import re
import resource
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
MANIFEST = 'cores/cpu07/verification/sources.json'
PREDICTOR = 'cores/cpu07/rtl/cpu07_predictor.sv'
ANCHOR = '    match_resolution = resolve_valid_i && pending_q &&\n'
REPLACEMENT = ("    // INTENTIONAL ISOLATED MUTATION: a valid prediction targets the wrong group.\n"
               "    prediction_o.next_pc = lookup_fallthrough_i + 64'd64;\n\n" + ANCHOR)
TRACE_SUFFIXES = ('hart0', 'hart1', 'memory')


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def relative(path: Path) -> str:
    return path.relative_to(ROOT).as_posix()


def logged(command: list[str], path: Path, timeout: int) -> tuple[int, str]:
    def no_core() -> None:
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    with path.open('w') as stream:
        stream.write('COMMAND ' + json.dumps(command) + '\n')
        stream.flush()
        process = subprocess.run(command, cwd=ROOT, stdout=stream, stderr=subprocess.STDOUT,
                                 timeout=timeout, check=False, preexec_fn=no_core)
    return process.returncode, path.read_text(errors='replace')


def fields(line: str, marker: str) -> dict[str, int]:
    payload = line.removeprefix(marker + ' ')
    if not re.fullmatch(r'[a-zA-Z0-9_]+=\d+(?: [a-zA-Z0-9_]+=\d+)*', payload):
        raise ValueError(f'malformed {marker} observation')
    pairs = [part.split('=', 1) for part in payload.split()]
    if len({key for key, _ in pairs}) != len(pairs):
        raise ValueError(f'duplicate fields in {marker}')
    return {key: int(value) for key, value in pairs}


def campaign(text: str, exit_code: int) -> tuple[dict, list[dict]]:
    if exit_code != 0 or re.search(r'%Error:|%Fatal:|^UVM_(?:ERROR|FATAL)', text, re.M):
        raise ValueError('both predictor variants must pass the real architectural campaign')
    if len(re.findall(r'^-[^\n]*: Verilog \$finish\s*$', text, re.M)) != 1:
        raise ValueError('campaign requires exactly one normal simulation finish')
    summaries = [line for line in text.splitlines() if line.startswith('CPU07_FAST_PASS ')]
    if len(summaries) != 1:
        raise ValueError('campaign lacks one CPU07_FAST_PASS summary')
    summary = fields(summaries[0], 'CPU07_FAST_PASS')
    if summary.get('cases') != 36 or summary.get('events', 0) < 5000 or summary.get('traps') != 9:
        raise ValueError('the full 36-case architectural campaign was not executed')
    cases = [fields(line, 'CPU07_CASE_PASS') for line in text.splitlines()
             if line.startswith('CPU07_CASE_PASS ')]
    observed = [fields(line, 'CPU07_ARCH_TRACE') for line in text.splitlines()
                if line.startswith('CPU07_ARCH_TRACE ')]
    if [row.get('case') for row in cases] != list(range(36)) or \
            [row.get('case') for row in observed] != list(range(36)):
        raise ValueError('missing, duplicate or reordered case/recovery observations')
    for index, (row, observation) in enumerate(zip(cases, observed)):
        expected = ((index // 2, index % 2, 0, 0, 0) if index < 4 else
                    ((index - 4) // 2, 1, 1, index % 2, index % 2))
        if tuple(row.get(key) for key in ('scenario', 'wide', 'prediction', 'gshare', 'smp')) != expected:
            raise ValueError(f'case {index} has an unexpected architectural configuration')
        if observation['wrong_predictions'] != observation['observed_recoveries'] or \
                row['recoveries'] != observation['observed_recoveries']:
            raise ValueError(f'case {index}: actual wrong predictions and recoveries disagree')
        row.update(observation)
        if index < 4 and row['wrong_predictions'] != 0:
            raise ValueError('disabled-predictor control case unexpectedly predicted')
    if sum(row['events'] for row in cases) != summary['events']:
        raise ValueError('per-case architectural event counts disagree with campaign summary')
    if sum(row['recoveries'] for row in cases) != summary['recoveries']:
        raise ValueError('per-case recovery counts disagree with campaign summary')
    return summary, cases


def transcripts(prefix: Path, cases: list[dict]) -> dict:
    files, events = {}, [0] * 36
    for suffix in TRACE_SUFFIXES:
        path = Path(str(prefix) + f'.{suffix}.trace')
        lines = path.read_text().splitlines()
        per_case = []
        if suffix == 'memory':
            if len(lines) != 36:
                raise ValueError('complete coherent memory snapshot missing for a case')
            for number, line in enumerate(lines):
                if not re.fullmatch(rf'MEMORY case={number} bytes=[0-9a-f]{{131072}}', line):
                    raise ValueError(f'incomplete coherent byte snapshot for case {number}')
                per_case.append(hashlib.sha256((line + '\n').encode()).hexdigest())
        else:
            group, number, count = [], 0, 0
            for line in lines:
                group.append(line)
                if re.fullmatch(rf'EVENT case={number} bits=[0-9a-f]+', line):
                    count += 1
                elif re.fullmatch(rf'STATE case={number} events=\d+ pc=[0-9a-f]{{16}} '
                                  r'csr=[0-9a-f]+ registers=[0-9a-f]{512}', line):
                    observed = int(re.search(r' events=(\d+) ', line)[1])
                    if count != observed or count == 0 or number >= 36:
                        raise ValueError(f'{suffix} case {number}: missing architectural retirement events')
                    events[number] += count
                    per_case.append(hashlib.sha256(('\n'.join(group) + '\n').encode()).hexdigest())
                    group, count, number = [], 0, number + 1
                else:
                    raise ValueError(f'{suffix} case {number}: malformed/reordered architectural transcript')
            if number != 36 or group:
                raise ValueError(f'{suffix}: missing per-case architectural state')
        files[suffix] = {'path': relative(path), 'sha256': digest(path), 'case_sha256': per_case}
    if events != [row['events'] for row in cases]:
        raise ValueError('transcript events disagree with independently checked campaign observations')
    return files


def validate_report(report: dict, *, check_files: bool = True) -> dict:
    """Revalidate retained artifacts, including exact mutant bytes and traces."""
    manifest = json.loads((ROOT / MANIFEST).read_text())
    expected_sources = set(manifest['tiers']['fast']['sources']) | {MANIFEST}
    if set(report['source_sha256']) != expected_sources or \
            set(report['runner_sha256']) != {'tools/check-cpu07-prediction.py'}:
        raise ValueError('wrong-predictor experiment source snapshot is incomplete')
    for name, value in {**report['source_sha256'], **report['runner_sha256']}.items():
        if digest(ROOT / name) != value:
            raise ValueError(f'wrong-predictor experiment is stale for {name}')
    if report.get('status') != 'passed' or not report.get('production_sources_unchanged'):
        raise ValueError('wrong-predictor experiment did not pass with unchanged production sources')
    if [row['id'] for row in report['variants']] != ['baseline', 'wrong_predictor']:
        raise ValueError('wrong-predictor experiment requires clean and mutated RTL binaries')
    original = (ROOT / PREDICTOR).read_text()
    if original.count(ANCHOR) != 1:
        raise ValueError('prediction mutation anchor changed; review required')
    for variant in report['variants']:
        for key in ('binary', 'build_log', 'run_log', 'compiled_predictor'):
            path = (ROOT / variant[key]).resolve()
            if not path.is_relative_to(ROOT) or (check_files and digest(path) != variant[key + '_sha256']):
                raise ValueError(f"{variant['id']}: stale or invalid {key}")
        expected = original if variant['id'] == 'baseline' else original.replace(ANCHOR, REPLACEMENT, 1)
        if (ROOT / variant['compiled_predictor']).read_text() != expected or variant['build_exit_code'] != 0:
            raise ValueError('wrong-predictor binary was not built from the exact isolated mutation')
        text = (ROOT / variant['run_log']).read_text()
        for key in ('build', 'run'):
            if not (ROOT / variant[key + '_log']).read_text().startswith(
                    'COMMAND ' + json.dumps(variant[key + '_command']) + '\n'):
                raise ValueError('recorded command differs from hashed execution log')
        summary, cases = campaign(text, variant['run_exit_code'])
        if summary != variant['summary'] or cases != variant['cases']:
            raise ValueError('recorded case observations differ from the actual run log')
        prefix = ROOT / variant['trace_prefix']
        if transcripts(prefix, cases) != variant['transcripts']:
            raise ValueError('architectural transcript evidence differs from retained files')
    baseline, mutant = report['variants']
    for suffix in TRACE_SUFFIXES:
        left, right = baseline['transcripts'][suffix], mutant['transcripts'][suffix]
        if left['sha256'] != right['sha256'] or left['case_sha256'] != right['case_sha256']:
            raise ValueError(f'{suffix}: deliberately wrong prediction changed architectural results')
        if (ROOT / left['path']).read_bytes() != (ROOT / right['path']).read_bytes():
            raise ValueError(f'{suffix}: architectural transcripts differ')
    for clean, wrong in zip(baseline['cases'], mutant['cases']):
        if clean['events'] != wrong['events']:
            raise ValueError('wrong prediction changed the committed instruction stream')
        if wrong['prediction'] and (wrong['wrong_predictions'] == 0 or
                                    wrong['recoveries'] <= clean['recoveries']):
            raise ValueError(f"case {wrong['case']}: wrong RTL prediction did not exercise additional real recovery")
    return report


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    default_tool = ROOT / '.tools/python/verilator/bin/verilator'
    parser.add_argument('--verilator', default=os.environ.get('VERILATOR') or
                        (str(default_tool) if default_tool.is_file() else 'verilator'))
    parser.add_argument('--jobs', type=int, default=2)
    parser.add_argument('--seed', type=int, default=1)
    parser.add_argument('--output', default='build/cpu07/results/wrong-predictor.json')
    args = parser.parse_args()
    if args.jobs < 1 or not 0 <= args.seed < 2**32:
        parser.error('jobs must be positive and seed must be an unsigned 32-bit integer')
    executable = shutil.which(args.verilator)
    if executable is None:
        parser.error(f'Verilator not found: {args.verilator}')
    manifest = json.loads((ROOT / MANIFEST).read_text())
    sources = manifest['tiers']['fast']['sources']
    original = (ROOT / PREDICTOR).read_text()
    output = Path(args.output)
    if not output.is_absolute():
        output = ROOT / output
    output.parent.mkdir(parents=True, exist_ok=True)
    report = {
        'schema_version': 1, 'cpu': 7, 'status': 'running', 'seed': args.seed,
        'timestamp_utc': dt.datetime.now(dt.timezone.utc).isoformat(),
        'verilator': subprocess.run([executable, '--version'], check=True, capture_output=True,
                                    text=True).stdout.strip(),
        'source_sha256': {name: digest(ROOT / name) for name in [*sources, MANIFEST]},
        'runner_sha256': {'tools/check-cpu07-prediction.py': digest(Path(__file__).resolve())},
        'semantics': 'Real CPU RTL, unchanged independent SV checkers, exact per-case/per-hart '
                     'semantic retirement, GPR/CSR state (excluding mcycle), and coherent-byte equality.',
        'variants': [],
    }
    output.write_text(json.dumps(report, indent=2) + '\n')
    try:
        if original.count(ANCHOR) != 1:
            raise ValueError('prediction mutation anchor changed; review required')
        for name in ('baseline', 'wrong_predictor'):
            directory = ROOT / 'build/cpu07/mutations' / name
            directory.mkdir(parents=True, exist_ok=True)
            predictor = ROOT / PREDICTOR
            if name != 'baseline':
                predictor = directory / 'cpu07_predictor.sv'
                predictor.write_text(original.replace(ANCHOR, REPLACEMENT, 1))
            mdir = directory / 'obj'
            temporary = None
            if os.environ.get('CPU_BUILD_TMPDIR') and os.environ.get('KEEP_GENERATED') != '1' and not mdir.is_symlink():
                temporary = Path(os.environ['CPU_BUILD_TMPDIR']).resolve() / f'cpu07-prediction-{os.getpid()}-{name}'
                temporary.mkdir(parents=True, exist_ok=False)
                if mdir.exists():
                    shutil.rmtree(mdir)
                mdir.symlink_to(temporary, target_is_directory=True)
            mdir.mkdir(parents=True, exist_ok=True)
            build_command = [executable, '--binary', '--timing', '--assert', '-Wall',
                             '-Wno-UNUSEDSIGNAL', '-Wno-UNUSEDPARAM', '-Wno-PINCONNECTEMPTY',
                             '-j', str(args.jobs), '--top-module', 'cpu07_tb', '--Mdir', str(mdir), '-o', 'cpu07_tb',
                             *[str(predictor) if source == PREDICTOR else str(ROOT / source) for source in sources]]
            print(f'BUILD CPU7 prediction experiment {name}', flush=True)
            build_log = directory / 'build.log'
            build_code, _ = logged(build_command, build_log, 3600)
            if build_code:
                raise ValueError(f'{name}: build failed; no experiment credit. See {relative(build_log)}')
            binary = mdir / 'cpu07_tb'
            prefix = directory / 'architecture'
            run_command = [str(binary), f'+SEED={args.seed}', '+NO_STALLS', '+MAX_DELAY=0',
                           f'+ARCH_TRACE={prefix}']
            run_log = directory / 'run.log'
            run_code, text = logged(run_command, run_log, 300)
            summary, cases = campaign(text, run_code)
            variant = {'id': name, 'build_exit_code': build_code, 'run_exit_code': run_code,
                       'build_command': build_command, 'run_command': run_command,
                       'trace_prefix': relative(prefix), 'summary': summary, 'cases': cases,
                       'transcripts': transcripts(prefix, cases)}
            for key, path in (('binary', binary), ('build_log', build_log), ('run_log', run_log),
                              ('compiled_predictor', predictor)):
                variant[key] = relative(path)
                variant[key + '_sha256'] = digest(path)
            report['variants'].append(variant)
            output.write_text(json.dumps(report, indent=2) + '\n')
            if os.environ.get('KEEP_GENERATED') != '1':
                for item in mdir.iterdir():
                    if item.name != binary.name:
                        shutil.rmtree(item) if item.is_dir() else item.unlink()
                if temporary is not None:
                    saved, mode = binary.read_bytes(), binary.stat().st_mode
                    mdir.unlink()
                    mdir.mkdir()
                    binary.write_bytes(saved)
                    binary.chmod(mode)
                    shutil.rmtree(temporary)
            print(f"PASS CPU7 {name}: cases=36 events={summary['events']} recoveries={summary['recoveries']}", flush=True)
        report['production_sources_unchanged'] = all(digest(ROOT / name) == value
                                                      for name, value in report['source_sha256'].items())
        report['status'] = 'passed'
        validate_report(report)
        report['equivalent_case_hart_streams'] = 72
        report['equivalent_memory_snapshots'] = 36
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
        report.update(status='failed', failure=str(error))
        output.write_text(json.dumps(report, indent=2) + '\n')
        print(f'FAIL CPU7 wrong-predictor experiment: {error}', file=sys.stderr)
        return 1
    output.write_text(json.dumps(report, indent=2) + '\n')
    print('PASS CPU7 wrong predictor: 72/72 architectural streams, 36/36 coherent memories, '
          '32/32 enabled cases with additional real recovery; production RTL unchanged')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
