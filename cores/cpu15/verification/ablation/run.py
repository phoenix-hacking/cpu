"""Rebuild or recheck the standalone CPU15 four-way workload experiment."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import resource
import runpy
import subprocess
import zipfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
BUILD = ROOT / 'obj_dir'
SPEC = ROOT / 'verification/evaluation'
FILELIST = HERE / 'ablation.f'
ARCHIVE = HERE / 'traces.zip'
RESULTS = HERE / 'results.json'
CHECK = runpy.run_path(str(SPEC / 'run.py'))
CONFIG = json.loads((SPEC / 'sources.json').read_text())
CONTROL = 'rtl/cpu15_replay_control.sv'
WIDTHS = (4, 6)
SEEDS = (1, 42)
TOP = 'cpu15_evaluation_tb'


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def sources():
    names = FILELIST.read_text().splitlines()
    rtl = (ROOT / 'rtl.f').read_text().splitlines()
    require(names[:len(rtl)] == rtl and len(set(names)) == len(names), 'Standalone RTL selection')
    for name in names:
        path = (ROOT / name).resolve()
        require(path.is_relative_to(ROOT) and path.is_file() and path.suffix == '.sv', name)
    return names


def mutant():
    spec = CONFIG['mutation']
    text = (ROOT / CONTROL).read_text()
    require(text.count(spec['old']) == 1, 'Expected one real data validation input')
    return text.replace(spec['old'], spec['new'])


def build(width, broken, args):
    dest = BUILD / ('ablation-check-mutant' if broken else f'ablation-{width}')
    dest.mkdir(parents=True, exist_ok=True)
    files = sources()
    if broken:
        override = dest / Path(CONTROL).name
        override.write_text(mutant())
        files[files.index(CONTROL)] = str(override.relative_to(ROOT))
    (dest / 'sources.f').write_text('\n'.join(files) + '\n')
    cmd = [args.verilator, '--binary', '--timing', '--unroll-count', '4', '--assert',
           f'-GWIDTH={width}', '-Wall', '-Wno-UNUSEDSIGNAL', '-Wno-UNUSEDPARAM',
           '-Wno-PINCONNECTEMPTY', '-Wno-PINMISSING', '--output-split-cfuncs', '500',
           '--output-groups', '48', '--output-groups-size', '8388608', '-j', str(args.jobs),
           '-MAKEFLAGS', 'OPT_FAST=-O0 OPT_SLOW=-O0', '-f', str(dest / 'sources.f'),
           '--top-module', TOP, '--Mdir', str(dest), '-o', 'sim']
    subprocess.run(cmd, cwd=ROOT, check=True)
    for seed in ((1,) if broken else SEEDS):
        stem = dest / f'seed-{seed}'
        with stem.with_suffix('.log').open('wb') as log:
            result = subprocess.run([str(dest / 'sim'), f'+SEED={seed}',
                                     f'+TRACE_FILE={stem}.trace'], cwd=ROOT,
                                    stdout=log, stderr=subprocess.STDOUT, timeout=1800)
        require((result.returncode != 0) == broken, f'Wrong exit status for {stem}')


def paths():
    for width in WIDTHS:
        dest = BUILD / f'ablation-{width}'
        require((dest / 'sources.f').read_bytes() == FILELIST.read_bytes(), 'Wrong nominal inputs')
        for seed in SEEDS:
            for suffix in ('log', 'trace'):
                yield f'w{width}/s{seed}.{suffix}', dest / f'seed-{seed}.{suffix}'
    dest = BUILD / 'ablation-check-mutant'
    replacement = (dest / Path(CONTROL).name).relative_to(ROOT)
    require((ROOT / replacement).read_text() == mutant(), 'Wrong validation mutation')
    require((dest / 'sources.f').read_text() == FILELIST.read_text().replace(CONTROL, str(replacement)),
            'Mutated file list has other changes')
    yield 'mutation.log', dest / 'seed-1.log'


def inspect(files):
    inputs = [ROOT / p for p in sources()] + [
        FILELIST, HERE / 'run.py', SPEC / 'run.py', SPEC / 'sources.json', ROOT / 'rtl.f']
    hashes = {p.relative_to(ROOT).as_posix(): digest(p.read_bytes()) for p in inputs}
    runs = {}
    expected = {'mutation.log'}
    reference = None
    for width in WIDTHS:
        for seed in SEEDS:
            name = f'w{width}/s{seed}'
            expected.update([name + '.log', name + '.trace'])
            params = dict(CONFIG['baseline_parameters'], WIDTH=width)
            log = files[name + '.log']
            trace = files[name + '.trace']
            require(b'Verilog $finish' in log, 'Missing normal termination')
            row = CHECK['positive'](log, trace, params, seed)
            require(row['summary']['records'] == 2208 and row['summary']['comparisons'] == 1656,
                    'Unexpected workload length')
            # Verify every architectural bit across widths and both latency seeds.
            if reference is None:
                reference = trace
            require(reference == trace, 'Architectural trace changed with width or seed')
            runs[name] = row
    require(set(files) == expected, 'Incorrect raw archive members')
    negative = CHECK['negative'](files['mutation.log'], CONFIG['mutation']['checker'])
    require(b'CPU15_EVAL_CASE workload=0 variant=0 ' in files['mutation.log']
            and 'workload=0 variant=1 ' in negative['fatal'], 'Wrong failed variant')
    return {'source_sha256': hashes, 'workloads': CONFIG['workloads'], 'variants': CONFIG['variants'],
            'mutation_sha256': digest(mutant().encode()), 'negative': negative, 'runs': runs,
            'scope': 'CPU15-V012, standalone RTL, default mechanism parameters, graduation open'}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('run', 'collect', 'validate'))
    parser.add_argument('--verilator', default=os.getenv('VERILATOR', 'verilator'))
    parser.add_argument('--jobs', type=int, default=2)
    args = parser.parse_args()
    if args.action == 'run':
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
        for width in WIDTHS:
            build(width, False, args)
        build(4, True, args)
    if args.action != 'validate':
        raw = {name: path.read_bytes() for name, path in paths()}
        record = inspect(raw)
        with zipfile.ZipFile(ARCHIVE, 'w') as archive:
            for name, content in sorted(raw.items()):
                archive.writestr(zipfile.ZipInfo(name), content, zipfile.ZIP_DEFLATED)
        record['archive_sha256'] = digest(ARCHIVE.read_bytes())
        RESULTS.write_text(json.dumps(record, indent=2, sort_keys=True) + '\n')
    with zipfile.ZipFile(ARCHIVE) as archive:
        require(len(archive.namelist()) == 9, 'Unexpected or repeated file')
        data = inspect({name: archive.read(name) for name in archive.namelist()})
    data['archive_sha256'] = digest(ARCHIVE.read_bytes())
    require(data == json.loads(RESULTS.read_text()), 'Stale results or changed evidence')
    print('CPU15 standalone ablations passed, 64 cases, 8832 retirements, 1 detected mutation')


if __name__ == '__main__':
    main()
