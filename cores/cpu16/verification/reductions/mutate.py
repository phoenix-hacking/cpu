"""Compile isolated, corrupted copies of the CPU16 datapath for V007."""
import hashlib
import json
from pathlib import Path
import re
import resource
import shutil
import subprocess
import tempfile

STAGE = Path(__file__).resolve().parents[2]
FOLDER = STAGE / 'obj_dir/folds-256'
CORE = 'rtl/cpu16_core.sv'
FP = 'rtl/cpu16_fp_lane.sv'
SOURCES = ('rtl.f', *(STAGE/'rtl.f').read_text().splitlines(), 'rtl/scalar/cpu05_fp_pkg.sv',
           'tb/cpu16_reductions_tb.sv', 'verification/reductions/tests.mk')
MUTANTS = {
    'index-eew': (CORE, 'GATHER16: src = read_element(op_q.vs1,idx,1);',
                  'GATHER16: src = read_element(op_q.vs1,idx,size);', 'CPU16_FOLD_DATA op=0'),
    'slide-tail': (CORE, "insert = idx + 1'b1 == vl_q;",
                   "insert = idx + 1'b1 == max_q;", 'CPU16_FOLD_DATA op=2'),
    'ordered-source': (CORE, 'GATHER16: src = read_element(op_q.vs1,idx,1);',
                       """FP_REDUCE: if (op_q.fp_fn==3 && vl_q>=2 && idx<2)
          src = 64'(idx ^ 16'd1);
        GATHER16: src = read_element(op_q.vs1,idx,1);""", 'CPU16_FOLD_FLAGS op=6'),
    'signal-nan': (FP, 'r.flags[4] = x.snan || y.snan;',
                   "r.flags[4] = 1'b0;", 'CPU16_FOLD_FLAGS op=7'),
}


def digest():
    paths = (*SOURCES, 'verification/reductions/mutate.py')
    return {path: hashlib.sha256((STAGE/path).read_bytes()).hexdigest() for path in paths}


def first_failure(cmd, directory, expected):
    result = subprocess.run(cmd, cwd=directory,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=360)
    first = next((line for line in result.stdout.splitlines() if re.search('%(Error|Fatal)', line)), '')
    if (result.returncode == 0 or '_PASS ' in result.stdout or '%Fatal' not in first or
            not re.search(': ' + re.escape(expected) + r'( |$)', first)):
        raise ValueError(f'Expected {expected}, got {first or result.stdout[-600:]}')
    return first


def challenge(name, verilator, jobs):
    path, old, new, marker = MUTANTS[name]
    hashes = digest()
    with tempfile.TemporaryDirectory(prefix='cpu16-fold-') as tmp:
        stage = Path(tmp)
        for relative in SOURCES:
            (stage/relative).parent.mkdir(exist_ok=True, parents=True)
            shutil.copyfile(STAGE/relative, stage/relative)
        target = stage/path
        prior = target.read_text()
        if prior.count(old) != 1:
            raise ValueError(f'Stale mutation {name}')
        target.write_text(prior.replace(old, new))
        binary = 'obj_dir/folds-256/sim'
        FOLDER.mkdir(parents=True, exist_ok=True)
        with (FOLDER/f'{name}.build.log').open('w') as log:
            subprocess.run(['make', '-f', 'verification/reductions/tests.mk', binary,
                            f'VERILATOR={verilator}', f'JOBS={jobs}', 'VLEN=256'], cwd=stage,
                           stdout=log, stderr=subprocess.STDOUT, check=True)
        failure = first_failure([binary, '+SEED=42'], stage, marker)
        if hashes != digest():
            raise ValueError('Source changed during mutation')
        version = subprocess.check_output([verilator, '--version'], text=True).strip()
        receipt = dict(hashes=hashes, failure=failure, simulator=version, name=name)
        (FOLDER/f'{name}.json').write_text(json.dumps(receipt, sort_keys=True)+'\n')
        print(name, failure, flush=True)


def run(verilator, jobs):
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    for name in MUTANTS:
        challenge(name, verilator, jobs)
