#!/usr/bin/env python3
"""Execute and validate the second CPU2 complete-core interaction campaign."""
from __future__ import annotations
import argparse
import hashlib
import importlib.util
import itertools
import json
from pathlib import Path
import re
import resource
import subprocess
import sys

HERE = Path(__file__).resolve().parent
STAGE = HERE.parents[1]
ROOT = STAGE.parents[1]
BUILD = ROOT / 'build/cpu02/backlog2'
TOP = 'cpu02_interaction_tb'
BENCH = HERE / f'{TOP}.sv'
REPORT = HERE / 'results.json'
CASES = HERE / 'cases.sv.inc'


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def rel(path):
    return path.relative_to(ROOT).as_posix()


def compiled_sources():
    return [STAGE / p for p in (STAGE/'rtl.f').read_text().splitlines()] + [STAGE/'tb/cpu01_ref_pkg.sv',BENCH]


def compile_command(verilator, jobs, origin):
    base=Path(origin)
    return [verilator,'--binary','--timing','--assert','-Wall','-Wno-UNUSEDSIGNAL','-Wno-UNUSEDPARAM',
            '-j',str(jobs),'-CFLAGS','-std=c++20','--top-module',TOP,'--Mdir',str(base/'build/cpu02/backlog2'),
            '-o','sim',*[str(base/rel(path)) for path in compiled_sources()]]


def bench_text():
    text = (STAGE / 'tb/cpu02_tb.sv').read_text()
    if text.count('  initial begin : suite\n') != 1:
        raise ValueError('canonical helper prefix changed')
    prefix = text.split('  initial begin : suite\n')[0]
    prefix = prefix.replace('module cpu02_tb;', f'module {TOP};')
    if prefix.count('    comparisons++;') != 1:
        raise ValueError('retirement observer anchor changed')
    prefix = prefix.replace('    comparisons++;', '    comparisons++;\n    if(watch_active && observed.pc==watched_pc)watched_retirements++;')
    return prefix + CASES.read_text()


def sources():
    paths = [STAGE / n for n in (STAGE / 'rtl.f').read_text().splitlines()]
    paths += [STAGE / 'rtl.f', STAGE / 'tb/cpu01_ref_pkg.sv', STAGE / 'tb/cpu02_tb.sv',
              STAGE / 'verification.md', STAGE / 'verification/contract.md',
              BENCH, CASES, Path(__file__).resolve(), HERE / 'test_archive.py', HERE / 'README.md']
    old = json.loads((STAGE / 'verification/backlog/results.json').read_text())
    paths += [ROOT / p for p in old['source_hashes']]
    paths += [STAGE / 'verification/backlog/results.json']
    return {rel(p): sha(p) for p in sorted(set(paths))}


def required():
    stages = [(d,s) for d in range(1,5) for s in range(3)
              if d == 1 or d == 2 and s != 2 or d >= 3 and s == 0]
    roles = [(k,p) for k in range(5) for p in range(3)
             if k == 0 and p < 2 or k == 1 or k in (2,3) and p == 0 or k == 4 and p == 1]
    return {
        'ALU': {(*ds,p,a,b,z) for ds in stages for p,a,b,z in itertools.product(range(2),range(10),range(10),range(3))},
        'LOAD': {(*kp,d,l) for kp in roles for d,l in itertools.product(range(1,5),range(2))},
        'STORE': {(a,d,p,w,l) for a,d,p,w,l in itertools.product(range(3),range(3),range(4),range(3),range(4))
                  if l % (1 << w) == 0},
        'BRANCH': {v for v in itertools.product(range(6),range(2),range(2),range(2),range(2),range(2)) if v[1] == 1 or v[-1] == 0},
        'JALR': {v for v in itertools.product(range(2),range(4),range(3),range(2)) if v[0] == 1 or v[-1] == 0},
    }


FIELDS = {'ALU': ('d','stage','port','producer','consumer','alias'),
          'LOAD': ('kind','port','d','latency'),
          'STORE': ('address','data','pressure','width','lane'),
          'BRANCH': ('kind','producer','port','taken','align','latency'),
          'JALR': ('producer','low','link','latency')}


def comparisons_for(name, key):
    if name == 'ALU':return 17 + key[0]
    if name == 'LOAD':return 13 + key[2]
    if name == 'STORE':
        wb=key[0] == 1 or key[1] == 1
        mem=key[0] == 2 or key[1] == 2
        return 15 + int(wb) + int(mem) + int(wb and not mem)
    if name == 'BRANCH':
        taken,misaligned=key[3:5]
        return 16 + (2 if key[1] == 0 else 1) + (0 if taken and misaligned else 1 if taken else 2)
    if name == 'JALR':return 14 + (2 if key[0] == 0 else 1) + int((key[1] & 2) == 0)
    raise ValueError('unknown comparison product')


def parse(text):
    if re.search(r'%(?:Error|Fatal):', text):
        raise ValueError('positive campaign contains an error')
    seen = {name: set() for name in FIELDS}
    cells = {}; pending_comparisons = None; checked_comparisons = 0
    for line in text.splitlines():
        if line.startswith('PASS '):
            match=re.search(r' compared=([0-9]+)$',line)
            if not match or pending_comparisons is not None:
                raise ValueError('missing or duplicate per-program comparison receipt')
            pending_comparisons=int(match[1])
            continue
        if not line.startswith('CPU02_B2_'):
            continue
        name = line.split()[0][9:]
        if name not in FIELDS:
            raise ValueError('unknown interaction witness')
        head = 'CPU02_B2_' + name + ' ' + ' '.join(f'{field}=([0-9]+)' for field in FIELDS[name]) + ' fire=1'
        tail = {'ALU':'', 'LOAD':r' waits=([0-9]+) datawait=([0-9]+)',
                'STORE':r' writes=1 shared=([01])', 'BRANCH':r' writes=([01])', 'JALR':' writes=0'}[name]
        match = re.fullmatch(head + tail, line)
        if not match:
            raise ValueError('malformed measured interaction')
        values = tuple(map(int, match.groups()))
        key = values[:len(FIELDS[name])]
        if key in seen[name]:
            raise ValueError('duplicate interaction')
        if pending_comparisons != comparisons_for(name,key):
            raise ValueError('program comparison count differs from its instruction/control path')
        checked_comparisons += pending_comparisons
        pending_comparisons = None
        if name == 'LOAD' and (key[2] == 1 and values[-2] == 0 or key[3] == 1 and values[-1] < 13):
            raise ValueError('load cell lacks observed interlock or response delay')
        if name == 'BRANCH' and values[-1] != int(key[3] == 0):
            raise ValueError('branch memory effect differs')
        if name == 'STORE' and values[-1] != int(key[0] == key[1] and key[0] != 0):
            raise ValueError('store alias/source identity differs')
        seen[name].add(key)
        label = name + ':' + ','.join(f'{field}={value}' for field,value in zip(FIELDS[name],key))
        cells[label] = 1
    if seen != required():
        raise ValueError(f'incomplete interaction products: { {k: len(v) for k,v in seen.items()} }')
    result = re.findall(r'^CPU02_BACKLOG2_PASS cells=4696 compared=([0-9]+)$', text, re.M)
    finishes = re.findall(r'^- [^\n]+: Verilog \$finish$', text, re.M)
    expected_comparisons=sum(comparisons_for(name,key) for name,values in required().items() for key in values)
    if (len(result) != 1 or int(result[0]) != expected_comparisons or checked_comparisons != expected_comparisons or
            pending_comparisons is not None or len(finishes) != 1):
        raise ValueError('missing successful complete campaign')
    return cells, int(result[0])


def negative(text, marker):
    fatals = re.findall(r'^\[[0-9]+\] %Fatal: ([^\n]+)$', text, re.M)
    errors = re.findall(r'^%Error: ([^\n]+)$', text, re.M)
    location = re.fullmatch(r'([^:]+):([0-9]+): Assertion failed in [^:]+: '+re.escape(marker)+r'(?: .*|)',fatals[0]) if len(fatals) == 1 else None
    if (len(fatals) != 1 or text.count('%Fatal:') != 1 or
            len(errors) != 1 or text.count('%Error:') != 1 or not location or
            not errors[0].endswith(f'{location[1]}:{location[2]}: Verilog $stop') or
            'CPU02_BACKLOG2_PASS' in text or '$finish' in text):
        raise ValueError('negative failed for an unrelated reason')


def old_check():
    path = STAGE / 'verification/backlog/run.py'
    spec = importlib.util.spec_from_file_location('cpu02_prior_backlog', path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.check()


def check():
    record = json.loads(REPORT.read_text())
    if (record.get('cpu') != 2 or record.get('schema_version') != 1 or record.get('status') != 'pass' or
            record.get('baseline_commit') != '4790e0c19ef02f79e20de240bcedcbd4bb2b96d8' or record.get('source_hashes') != sources()):
        raise ValueError('stale or invalid campaign source inventory')
    if BENCH.read_text() != bench_text():
        raise ValueError('derived testbench does not match reviewed helper prefix and cases')
    names = {'build.log','positive.log','bad_stage.log','bad_retirement.log'}
    if set(record['archive_sha256']) != names:
        raise ValueError('incomplete raw artifact inventory')
    for name,digest in record['archive_sha256'].items():
        if sha(HERE / name) != digest:
            raise ValueError('changed raw artifact')
    cases = record['runs']
    if record.get('build_inputs') != {rel(p):sha(p) for p in compiled_sources()}:
        raise ValueError('compiled input map differs from reviewed current inputs')
    if (not Path(record['origin_root']).is_absolute() or record['jobs'] not in (1,2) or
            record['build_command'] != compile_command(record['verilator'],record['jobs'],record['origin_root'])):
        raise ValueError('wrong compilation top, source inventory, flags or configuration')
    if [c['name'] for c in cases] != ['positive','bad_stage','bad_retirement']:
        raise ValueError('incorrect run inventory')
    for case in cases:
        expected = [] if case['name']=='positive' else ['+CORRUPT_STAGE'] if case['name']=='bad_stage' else ['+MUTATE_TRACE']
        if (case['command'] != [str(Path(record['origin_root'])/'build/cpu02/backlog2/sim'),*expected] or
                case['exit_code'] != (0 if not expected else 1) or
                case['binary_sha256'] != record['binary_sha256'] or
                not re.fullmatch(r'[a-f0-9]{64}', case['binary_sha256'])):
            raise ValueError('wrong command, executable or outcome')
        text = (HERE / f'{case["name"]}.log').read_text()
        if not text.startswith('COMMAND '+json.dumps(case['command'])+'\nBINARY_SHA256 '+case['binary_sha256']+'\n'):
            raise ValueError('run command not bound to its log')
    cells, compared = parse((HERE / 'positive.log').read_text())
    for name, marker in [('bad_stage','CPU02_BACKLOG2_STAGE:'),('bad_retirement','Architectural retirement mismatch')]:
        negative((HERE / f'{name}.log').read_text(), marker)
    old_check()
    cells.update({'repair:older_wb_rs1':1,'repair:older_wb_rs2':1})
    if record['cells'] != cells or record['defined'] != len(cells) or record['hit'] != len(cells) or record['unhit'] or record['compared_retirements'] != compared:
        raise ValueError('record differs from raw interaction observations')
    if record['build_exit_code'] != 0 or not (HERE/'build.log').read_text().startswith(
            'COMMAND '+json.dumps(record['build_command'])+'\nCOMPILED_INPUTS '+json.dumps(record['build_inputs'],sort_keys=True)+'\n'):
        raise ValueError('invalid compilation evidence')
    print(f'PASS CPU02 backlog2: 4696 complete-core cells; {compared} retirement comparisons; exact negative controls and current RTL repair witnesses')
    return record


def logged(command, path, header='', timeout=1200):
    def no_core():
        resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    with path.open('w') as log:
        log.write('COMMAND '+json.dumps(command)+'\n'+header);log.flush()
        return subprocess.run(command,cwd=ROOT,stdout=log,stderr=subprocess.STDOUT,timeout=timeout,preexec_fn=no_core).returncode


def execute(args):
    BENCH.write_text(bench_text())
    before=sources()
    BUILD.mkdir(parents=True,exist_ok=True)
    command=compile_command(args.verilator,args.jobs,str(ROOT))
    build_inputs={rel(p):sha(p) for p in compiled_sources()}
    code=logged(command,HERE/'build.log','COMPILED_INPUTS '+json.dumps(build_inputs,sort_keys=True)+'\n')
    if code:
        raise ValueError('interaction testbench compilation failed')
    runs=[]
    for name, flags in [('positive',[]),('bad_stage',['+CORRUPT_STAGE']),('bad_retirement',['+MUTATE_TRACE'])]:
        invocation=[str(BUILD/'sim'),*flags]
        code=logged(invocation,HERE/f'{name}.log','BINARY_SHA256 '+sha(BUILD/'sim')+'\n')
        if code != (0 if not flags else 1):
            raise ValueError(f'unexpected {name} exit {code}')
        runs.append(dict(name=name,command=invocation,exit_code=code,binary_sha256=sha(BUILD/'sim')))
    cells,compared=parse((HERE/'positive.log').read_text())
    old_check();cells.update({'repair:older_wb_rs1':1,'repair:older_wb_rs2':1})
    if before!=sources():
        raise ValueError('inputs changed while executing')
    record=dict(schema_version=1,cpu=2,status='pass',source_hashes=before,defined=len(cells),hit=len(cells),unhit=[],cells=cells,
                compared_retirements=compared,build_exit_code=0,build_command=command,build_inputs=build_inputs,
                origin_root=str(ROOT),jobs=args.jobs,verilator=args.verilator,binary_sha256=sha(BUILD/'sim'),runs=runs,
                archive_sha256={name:sha(HERE/name) for name in ['build.log','positive.log','bad_stage.log','bad_retirement.log']},
                baseline_commit='4790e0c19ef02f79e20de240bcedcbd4bb2b96d8',
                scope='CPU02 V001, V003, V004, V010 finite full-core interaction products, plus G005 current paired RTL failure/repair witnesses. No broader formal or graduation closure.')
    REPORT.write_text(json.dumps(record,indent=2,sort_keys=True)+'\n');check()


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action',choices=['run','check'])
    parser.add_argument('--verilator',default=str(ROOT/'.tools/python/verilator/bin/verilator'))
    parser.add_argument('--jobs',type=int,default=2)
    args=parser.parse_args()
    try:
        execute(args) if args.action=='run' else check()
    except (OSError,ValueError,KeyError,TypeError,subprocess.SubprocessError) as error:
        raise SystemExit(f'FAIL CPU02 backlog2: {error}') from error


if __name__=='__main__':
    main()
