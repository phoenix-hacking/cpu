#!/usr/bin/env python3
"""Execute/check the durable CPU1 x0, illegal encoding and fence campaign."""
from __future__ import annotations
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
STAGE = HERE.parents[1]
ROOT = HERE.parents[3]
TOP = 'cpu01_contract_tb'
RESULT = HERE / 'results.json'
CLASSES = {'opcode': 117, 'op_funct7': 1014, 'shift_funct7': 253,
           'funct3_0': 2, 'funct3_1': 3, 'funct3_2': 5, 'funct3_3': 7,
           'funct3_4': 7, 'system': 4107, 'ecall': 1, 'ebreak': 1}
NEGATIVES = ['CORRUPT_X0_OBSERVATION', 'CORRUPT_ILLEGAL_OBSERVATION', 'CORRUPT_FENCE_OBSERVATION']


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def source_paths():
    return [HERE / 'contract_tb.sv', HERE / 'run.py', HERE / 'test_archive.py', HERE / 'README.md',
            STAGE / 'verification.md', STAGE / 'verification/contract.md', STAGE / 'rtl.f',
            *[STAGE / x for x in (STAGE / 'rtl.f').read_text().splitlines()]]


def inventory():
    cells = {}
    # Independent ISA table: (number, permitted role subsets, data-fault cases).
    for op in range(37):
        if op < 10: roles = range(1, 8)
        elif op < 19 or op == 22 or 29 <= op < 34: roles = (1, 2, 3)
        elif 19 <= op < 22: roles = (1,)
        else: roles = (2, 4, 6)
        for role in roles:
            for fault in range(2 if op >= 29 else 1):
                cells[f'matrix=zero op={op} role={role} fault={fault}'] = 1
    for pre in range(9):
        for cls, count in CLASSES.items():
            cells[f'matrix=illegal class={cls} predecessor={pre}'] = count
    for pred in range(16):
        for succ in range(16):
            for before in range(2):
                for after in range(2):
                    for fields in range(2):
                        cells[f'matrix=fence pred={pred} succ={succ} before={before} after={after} fields={fields}'] = 1
    for fm in range(1, 16): cells[f'matrix=fm fm={fm}'] = 1
    return cells


def parse(text, returncode, negative=None):
    if negative:
        fatals = [line for line in text.splitlines() if '%Fatal:' in line]
        errors = [line for line in text.splitlines() if '%Error:' in line]
        fatal = re.fullmatch(r'\[\d+\] %Fatal: ([^:]+):(\d+): Assertion failed in [^:]+: CONTRACT_RETIRE(?: .*|)', fatals[0]) if len(fatals) == 1 else None
        error = re.fullmatch(r'%Error: ([^:]+):(\d+): Verilog \$stop', errors[0]) if len(errors) == 1 else None
        if (returncode != 1 or not fatal or not error or
                Path(error[1]).name != Path(fatal[1]).name or error[2] != fatal[2] or
                re.search(r'CPU\d+_[A-Z_]*PASS|Verilog \$finish', text)):
            raise ValueError(f'wrong negative diagnostic for {negative}, exit {returncode}')
        return {}
    if returncode or '%Error' in text or '%Fatal' in text:
        raise ValueError('positive simulator failure')
    cells = {}
    for line in text.splitlines():
        if line.startswith('CPU01_CELL'):
            match = re.fullmatch(r'CPU01_CELL (.+) hits=(\d+)', line)
            if not match or match[1] in cells: raise ValueError('malformed/duplicate cell')
            cells[match[1]] = int(match[2])
    if cells != inventory():
        missing = set(inventory()) - set(cells)
        wrong = {k: v for k, v in cells.items() if inventory().get(k) != v}
        raise ValueError(f'incomplete/extra cell inventory: missing={sorted(missing)[:3]}, wrong={list(wrong.items())[:3]}')
    summary = re.findall(r'^CPU01_CONTRACT_PASS zero=(\d+) illegal_cells=(\d+) illegal_trials=(\d+) fences=(\d+) compared=(\d+) data=(\d+)$', text, re.M)
    zeros = sum(k.startswith('matrix=zero') for k in cells)
    illegals = sum(k.startswith('matrix=illegal') for k in cells)
    trials = 9 * sum(CLASSES.values())
    fences = 16 * 16 * 2 * 2 * 2 + 15
    # Each zero cell executes two setup instructions plus the tested one;
    # illegal cells add one predecessor and the terminal instruction; fences
    # execute two setup instructions, two accesses and the fence.
    comparisons = zeros * 3 + trials * 4 + fences * 5
    data = sum(k.startswith('matrix=zero') and int(k.split('op=')[1].split()[0]) >= 29 for k in cells)
    data += 2 * sum(CLASSES.values()) + 2 * fences
    if len(summary) != 1 or tuple(map(int, summary[0])) != (zeros, illegals, trials, fences, comparisons, data):
        raise ValueError(f'invalid exact campaign summary: {summary}')
    return cells


def check():
    record = json.loads(RESULT.read_text())
    expected_sources = {str(p.relative_to(ROOT)): sha(p) for p in source_paths()}
    if record['source_hashes'] != expected_sources or record['status'] != 'pass':
        raise ValueError('stale/incomplete CPU1 source binding')
    cells = Counter()
    expected_names = {'delay-0', 'delay-3', *NEGATIVES}
    if {x['name'] for x in record['runs']} != expected_names or len(record['runs']) != len(expected_names):
        raise ValueError('incomplete or duplicate CPU1 run plan')
    for run in record['runs']:
        path = HERE / 'logs' / (run['name'] + '.log')
        if sha(path) != run['log_sha256']: raise ValueError('changed CPU1 raw log')
        negative = run['name'] if run['name'] in NEGATIVES else None
        args = ['+' + negative] if negative else ['+DELAY=' + run['name'][-1]]
        if run['arguments'] != args: raise ValueError('wrong CPU1 run arguments')
        cells.update(parse(path.read_text(), run['exit'], negative))
    if dict(cells) != record['cells'] or record['defined'] != len(inventory()) or record['unhit']:
        raise ValueError('incorrect CPU1 coverage reduction')
    return record


def publish(record):
    path = STAGE / 'verification/requirements.json'
    ledger = json.loads(path.read_text())
    evidence = str(RESULT.relative_to(ROOT))
    selectors = {'CPU01-V007': ('matrix=zero ',), 'CPU01-V008': ('matrix=illegal ',),
                 'CPU01-V011': ('matrix=fence ', 'matrix=fm ')}
    for row in ledger['requirements']:
        if row['id'] not in selectors: continue
        selected = sorted(k for k in record['cells'] if k.startswith(selectors[row['id']]))
        row['evidence'] = [{'kind': 'coverage', 'path': evidence,
                            'detail': 'Two timing schedules, independently checked full retirement/GPR/bus state, exact enumerated cross, and three checker-negative controls; durable raw logs and source fingerprints.'}]
        row['interaction_evidence'] = [{'interaction': interaction, 'path': evidence,
                                        'required_cells': selected, 'hit_cells': selected}
                                       for interaction in row['required_interactions']]
        row['status'], row['open'] = 'checked', []
    path.write_text(json.dumps(ledger, indent=2) + '\n')


def run(verilator, jobs):
    tool = str(Path(shutil.which(verilator) or verilator).resolve())
    sources = {str(p.relative_to(ROOT)): sha(p) for p in source_paths()}
    out = ROOT / 'build/cpu01/backlog'
    out.mkdir(parents=True, exist_ok=True)
    (HERE / 'logs').mkdir(exist_ok=True)
    records, cells = [], Counter()
    with tempfile.TemporaryDirectory(dir=out) as temp:
        cmd = [tool, '--binary', '--timing', '--assert', '-Wall', '-Wno-UNUSEDPARAM', '-Wno-UNUSEDSIGNAL',
               '-Wno-DECLFILENAME', '-CFLAGS', '-std=c++20', '-j', str(jobs),
               '-MAKEFLAGS', 'OPT_FAST=-O0 OPT_SLOW=-O0', '--top-module', TOP,
               '-f', 'rtl.f', 'verification/backlog/contract_tb.sv', '--Mdir', temp, '-o', 'sim']
        with (out / 'compile.log').open('w') as stream:
            subprocess.run(cmd, cwd=STAGE, stdout=stream, stderr=subprocess.STDOUT, check=True)
        for name in ['delay-0', 'delay-3', *NEGATIVES]:
            negative = name if name in NEGATIVES else None
            args = ['+' + negative] if negative else ['+DELAY=' + name[-1]]
            proc = subprocess.run([str(Path(temp) / 'sim'), *args], cwd=STAGE, text=True,
                                  stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=180)
            log = HERE / 'logs' / (name + '.log')
            log.write_text(proc.stdout)
            cells.update(parse(proc.stdout, proc.returncode, negative))
            records.append({'name': name, 'arguments': args, 'exit': proc.returncode, 'log_sha256': sha(log)})
        binary_sha = sha(Path(temp) / 'sim')
    if sources != {str(p.relative_to(ROOT)): sha(p) for p in source_paths()}: raise ValueError('sources changed during run')
    record = {'schema_version': 1, 'cpu': 1, 'status': 'pass', 'source_hashes': sources,
              'defined': len(inventory()), 'cells': dict(sorted(cells.items())), 'unhit': [], 'runs': records,
              'tools': {'verilator': subprocess.check_output([tool, '--version'], text=True).strip(),
                        'cxx': subprocess.check_output(['c++', '--version'], text=True).splitlines()[0]},
              'binary_sha256': binary_sha, 'compile_command': cmd,
              'scope': 'CPU01-V007 x0 instruction/role/access-result product; CPU01-V008 reserved-field/predecessor product; CPU01-V011 FENCE mask/order/ignored-fields product. Details and unreachable combinations are in the bound README.',
              'reproduce': 'python3 cores/cpu01/verification/backlog/run.py run --verilator /path/to/verilator --jobs 2'}
    RESULT.write_text(json.dumps(record, indent=2) + '\n')
    publish(check())


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', choices=('run', 'check'))
    parser.add_argument('--verilator', default='verilator')
    parser.add_argument('--jobs', type=int, default=2)
    args = parser.parse_args()
    if args.mode == 'run': run(args.verilator, args.jobs)
    record = check()
    print(f"PASS CPU1 backlog: {record['defined']} exact cells, two schedules, three intended checker rejections")
