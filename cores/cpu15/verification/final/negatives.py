"""Build single defective RTL variants outside the selected source tree."""
import json
import re
import resource
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT = Path('obj_dir/final')
FAULTS = json.loads((HERE/'faults.json').read_text())


def validate(name, log, rc):
    spec = FAULTS['mutants'][name]
    failure = [line for line in log.splitlines() if '%Fatal:' in line]
    if rc == 0 or len(failure) != 1 or spec['expected'] not in failure[0] or '_PASS ' in log:
        raise ValueError(f'{name} missed its designated checker: {log[-450:]}')
    if spec.get('cell') is not None and not re.search(r"\bcell=%d\b" % spec['cell'], failure[0]):
        raise ValueError(f'{name} rejected wrong cell')
    return spec['expected']


def run(name):
    m = FAULTS['mutants'][name]
    profile = m['profile']
    target = Path(m['file'])
    directory = OUT/'negative'/name
    directory.mkdir(exist_ok=True, parents=True)
    data = target.read_text()
    for old, new in m['edits']:
        if data.count(old) != 1 or new == old:
            raise ValueError(f'{name} unexpected source')
        data = data.replace(old, new)
    mutant = directory/target.name
    mutant.write_text(data)
    files = (OUT/profile/'list.f').read_text().splitlines()
    if profile in FAULTS['modules']:
        files = FAULTS['modules'][profile] + files[-1:]
    if files.count(str(target)) != 1:
        raise ValueError(target)
    files[files.index(str(target))] = str(mutant)
    flags = {'adapter_pressure-4': ['-GEXP_SLOTS=4'], 'squash_training_four-4': ['-GWIDTH=4'],
             'confidence-6': ['-GWIDTH=6']}
    args = ['verilator', '--binary', '--timing', '--assert', '--coverage-max-bins', '20000', '--unroll-count', '4',
            '-Wno-PINMISSING', '--output-groups', '12', '--output-groups-size', '8388608',
            '--output-split-cfuncs', '500', '-j', '2', '-MAKEFLAGS', 'OPT_FAST=-O0 OPT_SLOW=-O0',
            '--top-module', Path(files[-1]).stem, *flags.get(profile, []),
            '--Mdir', str(directory), '-o', 'sim', *files]
    with (directory/'build.log').open('w') as out:
        subprocess.run(args, stdout=out, stderr=subprocess.STDOUT, check=True, timeout=900)
    run = subprocess.run([directory/'sim', '+SEED=1'], text=True, stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT, timeout=900)
    (directory/'reject.log').write_text(run.stdout)
    (directory/'returncode').write_text(str(run.returncode))
    print(name, validate(name, run.stdout, run.returncode), flush=True)


if __name__ == '__main__':
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    for name in sys.argv[1:] or FAULTS['mutants']:
        run(name)
