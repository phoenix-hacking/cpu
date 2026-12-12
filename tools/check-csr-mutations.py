"""Reintroduce three historical defects in a disposable model of each CSR unit."""
import argparse
import re
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FAULTS = {
    'SIP_DELEGATION': (
        "if(q.mideleg[1])q.mip[1]<=wdata_i[1];",
        "if(q.mideleg[1] || $test$plusargs(\"FAULT_SIP_DELEGATION\")) "
        "q.mip[1]<=wdata_i[1] && q.mideleg[1];"),
    'SEIP_RMW': (
        "next_pending[9] = q.mip[9] | write_source_seip_i;",
        "next_pending[9] = $test$plusargs(\"FAULT_SEIP_RMW\") ? wdata_i[9] : "
        "(q.mip[9] | write_source_seip_i);"),
    'IRQ_DESTINATION_PRIORITY': (
        "q.mideleg[bit_number]==(destination==0)",
        "q.mideleg[bit_number]==(destination==int'($test$plusargs(\"FAULT_IRQ_DESTINATION_PRIORITY\")))"),
}


def run(n, verilator, jobs):
    unit = 'cpu05' if n <= 10 else 'cpu11'
    stage = ROOT / 'cores' / f'cpu{n:02}'
    output = ROOT / 'build' / stage.name / 'csr-mutations'
    output.mkdir(parents=True, exist_ok=True)
    filename = f'rtl/{unit}_csr.sv'
    top = unit + '_csr_boundary_tb'
    original = (stage / filename).read_text()
    mutant = original
    for name, (before, after) in FAULTS.items():
        if mutant.count(before) != 1:
            raise ValueError(f'Expected exactly one {name} mutation site in {filename}')
        mutant = mutant.replace(before, after)
    with tempfile.TemporaryDirectory(dir=output) as scratch:
        path = Path(scratch) / Path(filename).name
        path.write_text(mutant)
        sources = (stage / 'rtl.f').read_text().splitlines()
        sources[sources.index(filename)] = str(path)
        binary = Path(scratch) / 'obj/sim'
        args = [verilator, '--binary', '--timing', '--assert', '--top-module', top,
                '--Mdir', str(binary.parent), '-o', 'sim', '-j', str(jobs),
                '-MAKEFLAGS', 'OPT_FAST=-O0 OPT_SLOW=-O0', '--output-split-cfuncs', '500',
                '-Wall', '-Wno-UNUSEDPARAM', '-Wno-UNUSEDSIGNAL', '-Wno-PINMISSING',
                '-Wno-DECLFILENAME', '-Wno-PINCONNECTEMPTY',
                *sources, 'tb/cpu05_ref_pkg.sv', f'tb/{top}.sv']
        with (output / 'compile.log').open('w') as log:
            subprocess.run(args, stdout=log, stderr=subprocess.STDOUT, cwd=stage, check=True)
        for name in ['baseline', *FAULTS]:
            command = [binary] if name == 'baseline' else [binary, '+FAULT_' + name]
            result = subprocess.run(command, cwd=stage, text=True, timeout=300,
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            text = result.stdout
            (output / (name + '.log')).write_text(text)
            passed = re.findall(rf'^{unit.upper()}_CSR_BOUNDARY_PASS .* checks=1205601$', text, re.M)
            errors = re.findall(r'^.*%(?:Error|Fatal):.*$', text, re.M)
            if name == 'baseline':
                ok = result.returncode == 0 and len(passed) == 1 and not errors
            else:
                expected = unit.upper() + '_' + name
                # Verilator reports the assertion, then the matching $stop site.
                fatal = re.fullmatch(
                    rf'\[\d+\] %Fatal: {top}\.sv:(\d+): Assertion failed in '
                    rf'{top}\.verify: {expected} .+', errors[0]) if errors else None
                ok = (result.returncode == 1 and not passed and fatal and
                      errors[1:] == [f'%Error: tb/{top}.sv:{fatal[1]}: Verilog $stop'])
            if not ok:
                raise SystemExit(f'{stage.name} {name} unexpected exit {result.returncode}\n{text[-1000:]}')
            print(f'PASS {stage.name} {name}', flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cpu', required=True, type=int, choices=range(5, 15))
    parser.add_argument('--verilator', default='verilator')
    parser.add_argument('--jobs', type=int, default=1)
    opts = parser.parse_args()
    run(opts.cpu, opts.verilator, opts.jobs)
