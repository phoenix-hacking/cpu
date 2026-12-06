#!/usr/bin/env python3
"""Expose a missing CPU9 lifetime comparison with a real isolated RTL mutant.

CPU9 uses opaque monotonically allocated producer identities, not bit-packed
slot/generation tags. The mutant records the physical slot at allocation solely
to recover the slot component of an old identity; its result matcher then uses
that slot and deliberately omits the full live-owner identity comparison.
The unmodified independent SV ledger must reject a late old completion after
that same slot has a new, accepted, incomplete owner. Production RTL is never
rewritten, and checker observations are not corrupted in this experiment.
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
MANIFEST = 'cores/cpu09/verification/sources.json'
BACKEND = 'cores/cpu09/rtl/cpu09_backend.sv'
HISTORY_ANCHOR = '  always_comb begin : next_state\n'
HISTORY = '''  // ISOLATED MUTATION SUPPORT: recover each opaque identity's original
  // physical slot. This history never supplies values or changes dispatch.
  logic [2047:0] mutation_slot_valid_q;
  int unsigned mutation_slot_q[2048];
  function automatic logic mutation_same_slot(input logic[63:0] token, input int slot);
    if(token>=64'd2048)return 0;
    return mutation_slot_valid_q[int'(token)]&&mutation_slot_q[int'(token)]==32'(slot);
  endfunction
  always_ff @(posedge clk_i) begin
    if(!rst_ni)mutation_slot_valid_q<='0;
    else for(int lane=0;lane<2;lane++)if(allocation_o[lane].valid)begin
      assert(allocation_o[lane].token<64'd2048)else $fatal(1,"CPU09_MUTATION_HISTORY_BOUND");
      mutation_slot_valid_q[int'(allocation_o[lane].token)]<=1;
      mutation_slot_q[int'(allocation_o[lane].token)]<=advance(tail_q,32'(lane));
    end
  end

'''
MATCH_ANCHOR = '             rob_d[slot].token==result_i[selected_result].token)begin'
MATCH_REPLACEMENT = '             mutation_same_slot(result_i[selected_result].token,slot))begin'
EXPECTED_FATAL = ('CPU09_UNIT retired incomplete instruction '
                  'phase=V009 stale completion after exact ROB-slot reuse')


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def relative(path: Path) -> str:
    return path.relative_to(ROOT).as_posix()


def mutate(original: str) -> str:
    if original.count(HISTORY_ANCHOR) != 1 or original.count(MATCH_ANCHOR) != 1:
        raise ValueError('CPU9 mutation anchor changed; review the ownership implementation')
    return original.replace(HISTORY_ANCHOR, HISTORY + HISTORY_ANCHOR, 1).replace(
        MATCH_ANCHOR, MATCH_REPLACEMENT, 1)


def logged(command: list[str], path: Path, timeout: int) -> tuple[int, str]:
    def no_core() -> None:
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    with path.open('w') as stream:
        stream.write('COMMAND ' + json.dumps(command) + '\n')
        stream.flush()
        process = subprocess.run(command, cwd=ROOT, stdout=stream, stderr=subprocess.STDOUT,
                                 timeout=timeout, check=False, preexec_fn=no_core)
    return process.returncode, path.read_text(errors='replace')


def reuse_observation(text: str) -> dict:
    observations = re.findall(r'^CPU09_SLOT_REUSE old_token=(\d+) slot=(\d+) new_token=(\d+) '
                              r'accepted=(\d+) completed=(\d+)$', text, re.M)
    if len(observations) != 1:
        raise ValueError('exactly one observed old-result/new-owner physical-slot collision is required')
    values = dict(zip(('old_token', 'slot', 'new_token', 'accepted', 'completed'), map(int, observations[0])))
    if (values['old_token'] == values['new_token'] or not 0 <= values['slot'] < 4 or
            values['accepted'] != 1 or values['completed'] != 0):
        raise ValueError('stale result did not meet a different accepted, incomplete owner at its original slot')
    return values


def positive(text: str, exit_code: int, config: dict, seed: int) -> dict:
    if exit_code != 0 or re.search(r'%Fatal:|%Error:|^UVM_(?:ERROR|FATAL)', text, re.M):
        raise ValueError('clean CPU9 baseline did not pass')
    summaries = re.findall(r'^CPU09_UNIT_PASS ([^\n]+)$', text, re.M)
    if len(summaries) != 1 or not re.fullmatch(r'\w+=\d+(?: \w+=\d+)*', summaries[0]):
        raise ValueError('clean CPU9 baseline lacks exactly one complete unit summary')
    pairs = [part.split('=', 1) for part in summaries[0].split()]
    if len(set(k for k, _ in pairs)) != len(pairs):
        raise ValueError('duplicate fields in CPU9 baseline summary')
    summary = {key: int(value) for key, value in pairs}
    for key, expected in {**config['exact'], 'seed': seed}.items():
        if summary.get(key) != expected:
            raise ValueError(f'clean CPU9 baseline lacks exact {key}={expected}')
    for key, minimum in config['minimum'].items():
        if summary.get(key, 0) < minimum:
            raise ValueError(f'clean CPU9 baseline did not meet {key}>={minimum}')
    if len(re.findall(r'^-[^\n]*: Verilog \$finish\s*$', text, re.M)) != 1:
        raise ValueError('clean CPU9 baseline lacks a normal finish')
    return summary


def negative(text: str, exit_code: int) -> str:
    fatals = re.findall(r'^\[[0-9]+\] %Fatal: ([^\n]+)$', text, re.M)
    errors = re.findall(r'^%Error: ([^\n]+)$', text, re.M)
    location = re.match(r'([^:]+):([0-9]+):', fatals[0]) if len(fatals) == 1 else None
    if (exit_code != 1 or len(fatals) != 1 or EXPECTED_FATAL not in fatals[0] or
            not location or len(errors) != 1 or
            not errors[0].endswith(f'{location[1]}:{location[2]}: Verilog $stop') or
            re.search(r'CPU09_[A-Z_]*PASS|CPU09_NEGATIVE_SURVIVED|CPU09_MUTATION_HISTORY_BOUND', text)):
        raise ValueError('slot-only mutant was not rejected by the ordinary incomplete-retirement checker in V009')
    return fatals[0]


def validate_report(report: dict) -> dict:
    manifest = json.loads((ROOT / MANIFEST).read_text())
    config = manifest['tiers']['unit-small']
    if (report.get('status') != 'passed' or not report.get('production_sources_unchanged') or
            report.get('mutations_attempted') != 1 or report.get('mutations_detected') != 1):
        raise ValueError('CPU9 missing-lifetime RTL mutation has not passed')
    if set(report['source_sha256']) != set(config['sources']) | {MANIFEST} or \
            set(report['runner_sha256']) != {'tools/check-cpu09-generation.py'}:
        raise ValueError('CPU9 mutation source snapshot is incomplete')
    for name, value in {**report['source_sha256'], **report['runner_sha256']}.items():
        if digest(ROOT / name) != value:
            raise ValueError(f'CPU9 mutation evidence is stale for {name}')
    if [case['id'] for case in report['cases']] != ['baseline', 'slot_only']:
        raise ValueError('CPU9 mutation requires its clean and isolated mutant binaries')
    original = (ROOT / BACKEND).read_text()
    for case in report['cases']:
        for key in ('binary', 'build_log', 'run_log', 'compiled_backend'):
            path = (ROOT / case[key]).resolve()
            if not path.is_relative_to(ROOT) or digest(path) != case[key + '_sha256']:
                raise ValueError(f"{case['id']}: stale or invalid {key}")
        if case['build_exit_code'] != 0:
            raise ValueError('CPU9 failed compilation cannot establish checker detection')
        expected = original if case['id'] == 'baseline' else mutate(original)
        if (ROOT / case['compiled_backend']).read_text() != expected:
            raise ValueError('CPU9 compiled source differs from the reviewed isolated mutation')
        for key in ('build', 'run'):
            if not (ROOT / case[key + '_log']).read_text().startswith(
                    'COMMAND ' + json.dumps(case[key + '_command']) + '\n'):
                raise ValueError('CPU9 recorded command differs from its hashed execution log')
        text = (ROOT / case['run_log']).read_text()
        if case['slot_reuse'] != reuse_observation(text):
            raise ValueError('CPU9 retained slot-reuse observation differs from execution')
        if case['id'] == 'baseline':
            if case['summary'] != positive(text, case['run_exit_code'], config, report['seed']):
                raise ValueError('CPU9 retained baseline summary differs from execution')
        elif case['diagnostic'] != negative(text, case['run_exit_code']):
            raise ValueError('CPU9 retained mutation rejection differs from execution')
    if report['cases'][0]['slot_reuse'] != report['cases'][1]['slot_reuse']:
        raise ValueError('CPU9 clean and mutant variants did not exercise the same stale-owner collision')
    return report


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    default_tool = ROOT / '.tools/python/verilator/bin/verilator'
    parser.add_argument('--verilator', default=os.environ.get('VERILATOR') or
                        (str(default_tool) if default_tool.is_file() else 'verilator'))
    parser.add_argument('--jobs', type=int, default=2)
    parser.add_argument('--seed', type=int, default=1)
    parser.add_argument('--output', default='build/cpu09/results/generation-mutation.json')
    args = parser.parse_args()
    if args.jobs < 1 or not 0 <= args.seed < 2**32:
        parser.error('jobs must be positive and seed must be unsigned 32-bit')
    executable = shutil.which(args.verilator)
    if executable is None:
        parser.error(f'Verilator not found: {args.verilator}')
    manifest = json.loads((ROOT / MANIFEST).read_text())
    config = manifest['tiers']['unit-small']
    original = (ROOT / BACKEND).read_text()
    output = Path(args.output)
    if not output.is_absolute():
        output = ROOT / output
    output.parent.mkdir(parents=True, exist_ok=True)
    report = {'schema_version': 1, 'cpu': 9, 'status': 'running', 'seed': args.seed,
              'timestamp_utc': dt.datetime.now(dt.timezone.utc).isoformat(),
              'verilator': subprocess.run([executable, '--version'], check=True,
                                          capture_output=True, text=True).stdout.strip(),
              'source_sha256': {name: digest(ROOT / name) for name in [*config['sources'], MANIFEST]},
              'runner_sha256': {'tools/check-cpu09-generation.py': digest(Path(__file__).resolve())},
              'semantics': 'Actual isolated completion-ownership RTL mutation; ordinary independent '
                           'SV version ledger, no observation corruption, original physical slot '
                           'recovered from opaque token allocation history.', 'cases': []}
    output.write_text(json.dumps(report, indent=2) + '\n')
    try:
        for name in ('baseline', 'slot_only'):
            directory = ROOT / 'build/cpu09/mutations' / name
            directory.mkdir(parents=True, exist_ok=True)
            backend = ROOT / BACKEND
            if name != 'baseline':
                backend = directory / 'cpu09_backend.sv'
                backend.write_text(mutate(original))
            mdir = directory / 'obj'
            mdir.mkdir(parents=True, exist_ok=True)
            build_command = [executable, '--binary', '--timing', '--assert', '-Wall',
                             '-Wno-UNUSEDSIGNAL', '-Wno-UNUSEDPARAM', '-Wno-PINCONNECTEMPTY',
                             '-j', str(args.jobs), '--top-module', config['top'], '--Mdir', str(mdir),
                             '-o', config['binary'],
                             *[str(backend) if source == BACKEND else str(ROOT / source)
                               for source in config['sources']]]
            print(f'BUILD CPU9 lifetime experiment {name}', flush=True)
            build_log = directory / 'build.log'
            build_code, _ = logged(build_command, build_log, 600)
            if build_code:
                raise ValueError(f'{name} build failed; no mutation credit. See {relative(build_log)}')
            binary = mdir / config['binary']
            run_command = [str(binary), f'+SEED={args.seed}']
            run_log = directory / 'run.log'
            run_code, text = logged(run_command, run_log, 120)
            case = {'id': name, 'build_exit_code': build_code, 'run_exit_code': run_code,
                    'build_command': build_command, 'run_command': run_command,
                    'slot_reuse': reuse_observation(text)}
            if name == 'baseline':
                case['summary'] = positive(text, run_code, config, args.seed)
            else:
                case['diagnostic'] = negative(text, run_code)
                case['fatal_records'] = 1
            for key, path in (('binary', binary), ('build_log', build_log), ('run_log', run_log),
                              ('compiled_backend', backend)):
                case[key], case[key + '_sha256'] = relative(path), digest(path)
            report['cases'].append(case)
            output.write_text(json.dumps(report, indent=2) + '\n')
            if os.environ.get('KEEP_GENERATED') != '1':
                for item in mdir.iterdir():
                    if item.name != binary.name:
                        shutil.rmtree(item) if item.is_dir() else item.unlink()
            print(f'PASS CPU9 lifetime experiment {name}', flush=True)
        report.update(status='passed', mutations_attempted=1, mutations_detected=1,
                      production_sources_unchanged=all(digest(ROOT / name) == value
                                                       for name, value in report['source_sha256'].items()))
        validate_report(report)
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
        report.update(status='failed', failure=str(error))
        output.write_text(json.dumps(report, indent=2) + '\n')
        print(f'FAIL CPU9 lifetime experiment: {error}', file=sys.stderr)
        return 1
    output.write_text(json.dumps(report, indent=2) + '\n')
    print('PASS CPU9 actual missing-lifetime RTL mutant: clean baseline passed, exact ordinary '
          'checker rejection after same-slot/different-owner completion, production RTL unchanged')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
