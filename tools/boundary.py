"""Run independent architectural edge cases against a single stage."""
import argparse
import os
import re
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TIMINGS = [(1, 0), (42, 7)]


def suites(n):
    """Yield the top, extra compile inputs and checked end-of-run observations."""
    core = f'cpu{n:02}'
    if n <= 3:
        for split in range(2 if n == 3 else 1):
            cases = []
            for seed, delay in TIMINGS:
                for alternate in (0, 1):
                    fault, jump = split * alternate, (1 - split) * alternate
                    retired = (1 if fault else 12) if split else 25
                    flags = ['+SPLIT_FAULT' if fault else '+JUMP_WRAP'] if alternate else []
                    cases.append(([f'+SEED={seed}', f'+MAX_DELAY={delay}', *flags],
                                  f'CPU123_ADDRESS_BOUNDARY_PASS cpu={n} split={split} fault={fault} '
                                  f'jump={jump} seed={seed} delay={delay} retirements={retired} '))
            yield core + '_address_boundary_tb', (['-GSPLIT=1'] if split else []), cases
    elif n == 4:
        yield 'cpu04_pmp_boundary_tb', [], [
            ([], 'CPU04_PMP_BOUNDARY_PASS boundary_cases=1928448 lock_cases=48 checks=1928873$')]
    else:
        unit = 'cpu05' if n <= 10 else 'cpu11'
        yield unit + '_csr_boundary_tb', ['tb/cpu05_ref_pkg.sv'], [
            ([], unit.upper() + '_CSR_BOUNDARY_PASS alias_cases=96 seip_cases=96 '
             'reference_instruction_cases=96 priority_cases=393216 checks=1205601$')]
        harts = 2 if n == 6 else 1
        yield core + '_csr_retirement_tb', [], [
            ([f'+SEED={seed}', f'+MAX_DELAY={delay}'],
             f'INHERITED_CSR_PASS stage={n} cases={19*harts} events={127*harts} '
             f'requests=[1-9][0-9]* checks=[1-9][0-9]* seed={seed} max_delay={delay}$')
            for seed, delay in TIMINGS]
        if n >= 11:
            yield 'cpu11_cache_tb', [], [
                ([f'+SEED={seed}'], f'CPU11_CACHE_PASS seed={seed} checks=[1-9][0-9]* ')
                for seed in (1, 42, 257)]
        if n == 6:
            yield 'cpu06_quiesce_retry_tb', [], [
                ([f'+SEED={seed}', f'+MAX_DELAY={delay}'],
                 'CPU06_QUIESCE_RETRY_PASS cases=4 injected_errors=4 '
                 f'hold_checks=[1-9][0-9]* seed={seed} max_delay={delay}$')
                for seed, delay in [*TIMINGS, (257, 31)]]


def check(binary, cwd, args, pattern):
    run = subprocess.run([binary, *args], cwd=cwd, text=True, stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT, timeout=600)
    matches = re.findall('^' + pattern + '.*$', run.stdout, re.M)
    if run.returncode or len(matches) != 1 or re.search(r'^%(Error|Fatal)', run.stdout, re.M):
        raise SystemExit(f'{binary} {args} failed to produce exactly one {pattern}\n{run.stdout}')
    if pattern.startswith('CPU11_CACHE_PASS'):
        holds = re.findall(r'^CPU11_CACHE_ORDER_CELL hold=(\d+) writes=1 reads=2 hit=1 checks=[1-9]\d*$',
                           run.stdout, re.M)
        if holds != ['1', '8']:
            raise SystemExit(f'Cache ordering witnesses incomplete for {binary} {args}')
    print(matches[0], flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cpu', required=True, type=int, choices=range(1, 15))
    parser.add_argument('--verilator', default=os.environ.get('VERILATOR', 'verilator'))
    parser.add_argument('--jobs', type=int, default=2)
    parser.add_argument('--hardware', action='store_true',
                        help='Simulate synthesis-defined RTL with randomized initial storage')
    opts = parser.parse_args()
    stage = ROOT / 'cores' / f'cpu{opts.cpu:02}'
    output = ROOT / 'build' / stage.name / 'boundary'
    if opts.hardware:
        output = output / 'hardware'
    output.mkdir(parents=True, exist_ok=True)
    for top, extra, cases in suites(opts.cpu):
        with tempfile.TemporaryDirectory(dir=output) as work:
            command = [opts.verilator, '--cc', '--exe', '--main', '--timing', '--assert',
                       '-j', str(opts.jobs),
                       '--output-split-cfuncs', '500',
                       '--output-groups', '32', '--output-groups-size', '8388608',
                       '-Wall', '-Wno-PINMISSING', '-Wno-UNUSEDSIGNAL', '-Wno-UNUSEDPARAM',
                       '-Wno-PINCONNECTEMPTY', '-Wno-DECLFILENAME',
                       '--top-module', top, '-f', 'rtl.f', *extra, f'tb/{top}.sv',
                       '--Mdir', work, '-o', 'sim']
            if opts.hardware:
                command += ['-DSYNTHESIS', '--x-initial', 'unique', '--x-assign', 'unique']
            if opts.cpu >= 12:
                command += ['--unroll-count', '4' if opts.cpu == 14 else '8']
            log = output / (top + ('-split' if '-GSPLIT=1' in extra else '') + '.log')
            with log.open('w') as stream:
                build = subprocess.run(command, cwd=stage, stdout=stream, stderr=subprocess.STDOUT)
                if not build.returncode:
                    compile_cpp = ['make', '-C', work, '-f', f'V{top}.mk', '-j', str(opts.jobs),
                                   'OPT_FAST=-O0', 'OPT_SLOW=-O0']
                    build = subprocess.run(compile_cpp, cwd=stage, stdout=stream, stderr=subprocess.STDOUT)
            if build.returncode:
                raise SystemExit(f'Build failed. See {log}\n{log.read_text()[-2500:]}')
            for args, pattern in cases:
                if opts.hardware:
                    args = ['+verilator+rand+reset+2', '+verilator+seed+257', *args]
                check(Path(work) / 'sim', stage, args, pattern)


if __name__ == '__main__':
    main()
