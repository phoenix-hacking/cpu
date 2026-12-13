#!/usr/bin/env python3
"""Execute/recheck CPU2 forwarding priority and its reduced production-RTL proof.

The proof cone is mechanically extracted from cpu02_core.sv, never retyped.
The simulator drives instructions through the unmodified complete core. Check
mode revalidates archived observations and source identity without a simulator.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.metadata
import itertools
import json
import os
from pathlib import Path
import re
import resource
import subprocess
import sys

HERE = Path(__file__).resolve().parent
STAGE = HERE.parents[1]
ROOT = STAGE.parents[1]
BUILD = ROOT / 'build/cpu02/forwarding-backlog'
REPORT = HERE / 'results.json'
TOP = 'cpu02_forwarding_matrix_tb'
CORE = STAGE / 'rtl/cpu02_core.sv'
TEMPLATE = HERE / 'forwarding_proof.sv.in'
KINDS = ['OP_ALU', 'OP_LUI', 'OP_AUIPC', 'OP_JAL', 'OP_JALR', 'OP_BRANCH',
         'OP_LOAD', 'OP_STORE', 'OP_FENCE', 'OP_ECALL', 'OP_EBREAK']


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def relative(path):
    return path.relative_to(ROOT).as_posix()


def sources():
    names = (STAGE / 'rtl.f').read_text().splitlines()
    paths = [STAGE / n for n in names]
    paths += [STAGE / 'rtl.f', STAGE / 'tb/cpu01_ref_pkg.sv',
              STAGE / f'tb/{TOP}.sv', STAGE / 'verification.md',
              STAGE / 'verification/contract.md', TEMPLATE, Path(__file__).resolve()]
    return {relative(p): sha(p) for p in sorted(paths)}


def mutation(text, name):
    if name.startswith('older_wb_rs'):
        port = int(name[-1])
        before = f'if (mem_q.valid && mem_q.trace.rd_we && mem_q.trace.rd_addr == ex_q.dec.rs{port}) begin'
        after = (f'if (mem_q.valid && mem_q.trace.rd_we && mem_q.trace.rd_addr == ex_q.dec.rs{port} && '
                 f'!(wb_forwardable && wb_q.trace.rd_addr == ex_q.dec.rs{port})) begin')
    elif name == 'ignore_mem_wait':
        before = 'if (mem_forwardable) begin'
        if text.count(before) != 2:
            raise ValueError('MEM-readiness mutation inventory changed')
        return text.replace(before, 'if (1\'b1) begin', 1)
    else:
        raise ValueError('unknown mutation')
    if text.count(before) != 1:
        raise ValueError('priority mutation anchor changed')
    return text.replace(before, after)


def proof_text(original):
    package = (STAGE / 'rtl/cpu01_pkg.sv').read_text()
    match = re.search(r'typedef enum logic \[3:0\] \{([^{}]*)\} op_kind_e;', package)
    if not match or [x.strip() for x in match[1].split(',')] != KINDS:
        raise ValueError('operation enum changed; review the proof interface')
    start = original.index('  always_comb begin\n    ex_uses_rs1 =')
    end = original.index('\n\n  always_comb begin', start + 1)
    cone = original[start:end]
    assignments = []
    for name in ('wb_forwardable', 'mem_complete', 'mem_forwardable'):
        found = re.findall(r'  assign ' + name + r' = [^;]+;', original)
        if len(found) != 1:
            raise ValueError('forwarding cone assignment inventory changed')
        assignments += found
    cone = '\n'.join(assignments) + '\n' + cone
    aliases = {
        'ex_q.valid': 'ex_valid', 'ex_q.trap': 'ex_trap',
        'ex_q.dec.illegal': 'ex_illegal', 'ex_q.dec.kind': 'ex_kind',
        'ex_q.dec.use_imm': 'ex_immediate', 'ex_q.dec.rs1': 'ex_source1',
        'ex_q.dec.rs2': 'ex_source2', 'ex_q.rs1_value': 'retained1',
        'ex_q.rs2_value': 'retained2', 'mem_q.valid': 'mem_valid',
        'mem_q.trace.trap': 'mem_trap', 'mem_q.trace.rd_we': 'mem_we',
        'mem_q.trace.rd_addr': 'mem_rd', 'mem_q.trace.rd_wdata': 'mem_value',
        'mem_q.is_load': 'mem_load', 'mem_q.is_store': 'mem_store',
        'mem_q.done': 'mem_done', 'wb_q.valid': 'wb_valid',
        'wb_q.trace.trap': 'wb_trap', 'wb_q.trace.rd_we': 'wb_we',
        'wb_q.trace.rd_addr': 'wb_rd', 'wb_q.trace.rd_wdata': 'wb_value',
    }
    for before, after in sorted(aliases.items(), key=lambda x: -len(x[0])):
        cone = cone.replace(before, after)
    if re.search(r'\b(?:ex|mem|wb)_q\.', cone):
        raise ValueError('unbound live RTL state in the extracted cone')
    constants = '\n  '.join(f'localparam [3:0] {name} = 4\'d{i};' for i, name in enumerate(KINDS))
    template = TEMPLATE.read_text()
    if template.count('@OP_KINDS@') != 1 or template.count('@RTL_CONE@') != 1:
        raise ValueError('proof template marker inventory changed')
    return template.replace('@OP_KINDS@', constants).replace('@RTL_CONE@', cone)


def run_logged(command, log, cwd, env=None, timeout=600):
    def no_core():
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    with log.open('w') as output:
        output.write('COMMAND ' + json.dumps(command) + '\n')
        output.flush()
        result = subprocess.run(command, cwd=cwd, env=env, stdout=output,
                                stderr=subprocess.STDOUT, timeout=timeout,
                                preexec_fn=no_core)
    return result.returncode


def parse_positive(text):
    pattern = (r'CPU02_FORWARD_CELL source=([01]) matches=([0-3]) zero=([01]) stalled=([01]) '
               r'forward=([0-2]) antecedents=1 captures=1 retirements=1 value=([0-9a-f]{8})')
    found = {}
    for line in text.splitlines():
        if not line.startswith('CPU02_FORWARD_CELL'):
            continue
        match = re.fullmatch(pattern, line)
        if not match:
            raise ValueError('malformed forwarding-cell observation')
        source, mask, zero, stalled, forwarding = map(int, match.groups()[:5])
        cell = f'source={source},matches={mask},zero={zero},stalled={stalled}'
        expected = 0 if zero else (0 if stalled else 2) if mask & 2 else 1 if mask & 1 else 0
        value = 0 if zero else 456 if mask & 2 else 123 if mask & 1 else 11
        if cell in found or forwarding != expected or int(match[6], 16) != value:
            raise ValueError('duplicate or incorrect forwarding-cell outcome')
        found[cell] = 1
    required = {f'source={s},matches={m},zero={z},stalled={w}'
                for s, m, z, w in itertools.product(range(2), range(4), range(2), range(2))}
    if set(found) != required or text.count('CPU02_FORWARD_MATRIX_PASS cells=32 compared_retirements=384') != 1:
        raise ValueError('incomplete forwarding Cartesian product')
    if re.search(r'^%(?:Error|Fatal)|^\[\d+\] %Fatal:', text, re.M):
        raise ValueError('passing matrix contains a simulator failure')
    return found


def check_negative(text):
    fatals = re.findall(r'^\[\d+\] %Fatal: ([^\n]+)$', text, re.M)
    errors = re.findall(r'^%Error: ([^\n]+)$', text, re.M)
    location = re.match(r'([^:]+):([0-9]+):', fatals[0]) if len(fatals) == 1 else None
    if (len(fatals) != 1 or ': CPU02_FORWARD_PRIORITY:' not in fatals[0] or
            text.count('%Fatal:') != 1 or text.count('%Error:') != 1 or
            not location or len(errors) != 1 or
            not errors[0].endswith(f'{location[1]}:{location[2]}: Verilog $stop') or
            'CPU02_FORWARD_MATRIX_PASS' in text):
        raise ValueError('mutation did not fail at the intended forwarding oracle')


def sat_script(harness, mode):
    script = (f'read_verilog -sv {relative(harness)}; '
              'prep -top cpu02_forwarding_proof -flatten; opt; ')
    if mode == 'baseline':
        script += 'sat -verify -prove bad 0 -show-ports; '
        for bit in range(16):
            script += f'sat -set witnesses[{bit}] 1 -show-ports; '
    else:
        script += 'sat -falsify -prove bad 0 -show-ports; '
    return script


def check():
    record = json.loads(REPORT.read_text())
    if record.get('schema_version') != 1 or record.get('status') != 'pass' or record.get('cpu') != 2:
        raise ValueError('invalid campaign result')
    if record.get('source_hashes') != sources():
        raise ValueError('forwarding evidence is stale for the current source inventory')
    expected_logs = {'logs/baseline-build.log', 'logs/baseline.log', 'logs/baseline-proof.log',
                     'logs/older_wb_rs1-build.log', 'logs/older_wb_rs1.log',
                     'logs/older_wb_rs2-build.log', 'logs/older_wb_rs2.log',
                     'logs/older_wb_rs1-proof.log', 'logs/older_wb_rs2-proof.log',
                     'logs/ignore_mem_wait-proof.log'}
    if set(record.get('archive_sha256', {})) != expected_logs:
        raise ValueError('archive log inventory changed')
    for name, digest in record['archive_sha256'].items():
        if sha(HERE / name) != digest:
            raise ValueError(f'changed archived log {name}')
    positive = parse_positive((HERE / 'logs/baseline.log').read_text())
    if (record.get('cells') != positive or record.get('defined') != 32 or
            record.get('hit') != 32 or record.get('unhit') != []):
        raise ValueError('recorded cells do not match executed observations')
    simulation = record.get('simulation', [])
    if [x.get('name') for x in simulation] != ['baseline', 'older_wb_rs1', 'older_wb_rs2']:
        raise ValueError('missing positive or RTL mutation control')
    original = CORE.read_text()
    for case in simulation:
        name = case['name']
        text = (HERE / f'logs/{name}.log').read_text()
        if (case['build_exit_code'] != 0 or case['run_exit_code'] != (0 if name == 'baseline' else 1) or
                not re.fullmatch(r'[0-9a-f]{64}', case.get('binary_sha256', ''))):
            raise ValueError('build failure or unrelated termination is not a mutation detection')
        for field, filename in [('build_command', f'logs/{name}-build.log'), ('run_command', f'logs/{name}.log')]:
            if not (HERE / filename).read_text().startswith('COMMAND ' + json.dumps(case[field]) + '\n'):
                raise ValueError('command differs from its archived log')
        if name != 'baseline':
            check_negative(text)
            compiled = (HERE / 'mutants' / name / 'cpu02_core.sv').read_text()
            if compiled != mutation(original, name):
                raise ValueError('archived RTL mutant differs from the exact mutation')
    proofs = record.get('proofs', [])
    if [p.get('name') for p in proofs] != ['baseline', 'older_wb_rs1', 'older_wb_rs2', 'ignore_mem_wait']:
        raise ValueError('incomplete proof/counterexample inventory')
    for proof in proofs:
        name = proof['name']
        harness = HERE / f'{name}-proof.sv'
        expected = proof_text(original if name == 'baseline' else mutation(original, name))
        if harness.read_text() != expected or proof['script'] != sat_script(harness, name):
            raise ValueError('proof is not the current mechanically extracted RTL cone')
        if (len(proof['command']) != 4 or proof['command'][1:] !=
                [relative(Path(__file__).resolve()), '_sat', proof['script']]):
            raise ValueError('formal invocation does not execute the recorded proof script')
        log = (HERE / f'logs/{name}-proof.log').read_text()
        if proof['exit_code'] != 0 or 'ERROR:' in log or not log.startswith('COMMAND ' + json.dumps(proof['command']) + '\n'):
            raise ValueError('formal tool failed or command identity changed')
        if name == 'baseline':
            if (log.count('SAT proof finished - no model found: SUCCESS!') != 1 or
                    log.count('SAT solving finished - model found:') != 16):
                raise ValueError('missing proof or non-vacuity witness')
        elif log.count('SAT proof finished - model found: FAIL!') != 1:
            raise ValueError('mutated cone did not produce the required counterexample')
    print('PASS CPU02 backlog: 32/32 live forwarding cells; 384 retirements; '
          '2 RTL mutations; arbitrary-value cone proof; 16 non-vacuity witnesses; 3 proof counterexamples')
    return record


def execute(args):
    BUILD.mkdir(parents=True, exist_ok=True)
    (HERE / 'logs').mkdir(exist_ok=True)
    before = sources()
    original = CORE.read_text()
    env = os.environ.copy()
    if args.formal_pythonpath:
        env['PYTHONPATH'] = args.formal_pythonpath + os.pathsep + env.get('PYTHONPATH', '')
    simulations = []
    for name in ('baseline', 'older_wb_rs1', 'older_wb_rs2'):
        source_paths = [STAGE / p for p in (STAGE / 'rtl.f').read_text().splitlines()]
        if name != 'baseline':
            mutated = HERE / 'mutants' / name / 'cpu02_core.sv'
            mutated.parent.mkdir(parents=True, exist_ok=True)
            mutated.write_text(mutation(original, name))
            source_paths = [mutated if p == CORE else p for p in source_paths]
        obj = BUILD / name
        command = [args.verilator, '--binary', '--timing', '--assert', '-Wall',
                   '-j', str(args.jobs), '-CFLAGS', '-std=c++20', '--top-module', TOP,
                   '--Mdir', str(obj), '-o', 'sim', *[str(p) for p in source_paths],
                   str(STAGE / 'tb/cpu01_ref_pkg.sv'), str(STAGE / f'tb/{TOP}.sv')]
        build_code = run_logged(command, HERE / f'logs/{name}-build.log', ROOT)
        if build_code:
            raise ValueError(f'{name} failed compilation')
        run_command = [str(obj / 'sim')]
        code = run_logged(run_command, HERE / f'logs/{name}.log', ROOT)
        text = (HERE / f'logs/{name}.log').read_text()
        if name == 'baseline':
            cells = parse_positive(text)
            if code != 0:
                raise ValueError('baseline exited unsuccessfully')
        else:
            check_negative(text)
            if code != 1:
                raise ValueError('wrong mutant termination code')
        simulations.append(dict(name=name, build_command=command, build_exit_code=build_code,
                                run_command=run_command, run_exit_code=code,
                                binary_sha256=sha(obj / 'sim')))
        print(f'CPU02 simulation {name}: expected outcome', flush=True)
    proofs = []
    for name in ('baseline', 'older_wb_rs1', 'older_wb_rs2', 'ignore_mem_wait'):
        harness = HERE / f'{name}-proof.sv'
        harness.write_text(proof_text(original if name == 'baseline' else mutation(original, name)))
        script = sat_script(harness, name)
        command = [sys.executable, relative(Path(__file__)), '_sat', script]
        code = run_logged(command, HERE / f'logs/{name}-proof.log', ROOT, env=env)
        if code:
            raise ValueError(f'{name} formal command failed')
        proofs.append(dict(name=name, command=command, script=script, exit_code=code))
    if before != sources():
        raise ValueError('source changed during the campaign')
    record = dict(schema_version=1, cpu=2, status='pass', source_hashes=before,
                  defined=32, hit=32, unhit=[], cells=cells,
                  simulation=simulations, proofs=proofs,
                  archive_sha256={p.relative_to(HERE).as_posix(): sha(p)
                                  for p in sorted((HERE / 'logs').glob('*.log'))},
                  scope='CPU02-V002: live full-core match-mask × zero destination × EX stall × source-port product; '
                        'arbitrary 32-bit producer/retained values in the extracted combinational cone. '
                        'No whole-pipeline sequential proof, liveness, or full-stage closure is claimed.',
                  tools={'verilator': subprocess.check_output([args.verilator, '--version'], text=True).strip(),
                         'cxxflags': '-std=c++20'},
                  reproduce='python3 cores/cpu02/verification/backlog/run.py run --verilator /path/to/verilator '
                            '--formal-pythonpath /path/to/pyosys --jobs 2')
    REPORT.write_text(json.dumps(record, indent=2, sort_keys=True) + '\n')
    check()


def main():
    if len(sys.argv) > 1 and sys.argv[1] == '_sat':
        from pyosys import libyosys as ys
        print('Pyosys', importlib.metadata.version('pyosys'), flush=True)
        ys.run_pass(sys.argv[2], ys.Design())
        return
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('run', 'check'))
    parser.add_argument('--verilator', default=str(ROOT / '.tools/python/verilator/bin/verilator'))
    parser.add_argument('--formal-pythonpath', default='')
    parser.add_argument('--jobs', type=int, default=2)
    args = parser.parse_args()
    if args.jobs < 1:
        parser.error('--jobs must be positive')
    try:
        execute(args) if args.action == 'run' else check()
    except (ValueError, KeyError, TypeError, OSError, subprocess.SubprocessError) as error:
        raise SystemExit(f'FAIL CPU02 backlog: {error}') from error


if __name__ == '__main__':
    main()
