"""Execute the pinned kernel and two-hart regressions. All DUT oracles are SV."""
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from pathlib import Path
import argparse
import json
import os
import re
import subprocess
import tempfile

from image import pack

HERE = Path(__file__).resolve().parent
STAGE = HERE.parents[1]
ROOT = STAGE.parents[1]
OUT = STAGE/'obj_dir/kernel'
LINUX = 'a63096b2147411d683cecbf87622bb2ff4885bac2b3641d3d4f10250c89cdcf8'
SEEDS = (1, 2, 17, 42)
DELAYS = (0, 7)
MUTATIONS = {1: 'G17_RETURN_ID', 2: 'G17_RETURN_VALUE', 3: 'G17_ARCH_REGISTER',
             4: 'G17_ACQUIRE', 5: 'G17_VECTOR_DATA', 6: 'G17_KERNEL_PRIV', 7: 'G17_FENCED_SB'}
PCS = ('start_kernel', 'smp_callin', 'cpu17_primary', 'cpu17_secondary')
FILES = ('arch/riscv/boot/Image', 'cpu17.dtb', '.config', 'cpu17.hex', 'symbols.json')


def require(condition, what):
    if not condition:
        raise ValueError(what)


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def inputs():
    paths = [STAGE/'rtl.f', STAGE/'tb/cpu17_kernel_tb.sv']
    paths += [STAGE/p for p in paths[0].read_text().splitlines()]
    paths += [p for p in HERE.iterdir() if p.suffix in ('.sv', '.svh', '.py', '.dts', '.sh', '.c', '.mk')
              and p.name not in ('validate.py', 'test_archive.py')]
    return {str(p.relative_to(ROOT)): digest(p) for p in sorted(paths)}


def binary(kind):
    d = STAGE/'obj_dir'/kind
    top = 'cpu17_' + kind + ('' if kind == 'reference' else '_tb')
    lines = (d/f'V{top}__verFiles.dat').read_text().splitlines()
    command = next(l for l in lines if l.startswith('C "'))
    require('--assert' in command and '-DSYNTHESIS' not in command and top in command, kind+' flags')
    stamps = {}
    for line in lines:
        if line.startswith('S '):
            f = line.split()
            stamps[line.split('"')[-2]] = int(f[1]), int(f[5])*10**9 + int(f[6])
    names = (['verification/kernel/differential.svh'] if kind == 'reference' else
             ['rtl.f', *(STAGE/'rtl.f').read_text().splitlines()])
    names.append(('tb/' if kind == 'kernel' else 'verification/kernel/') + top + '.sv')
    for name in names:
        st = (STAGE/name).stat()
        require(stamps.get(name) == (st.st_size, st.st_mtime_ns), 'rebuild '+name)
    return str(d/'sim')


def launch(args, expect=None):
    result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=3600)
    if expect:
        first = next((l for l in result.stdout.splitlines() if '%Fatal:' in l), '')
        require(result.returncode != 0 and re.search(r'\b'+expect+r'\b', first),
                f'expected {expect}, got {result.stdout[-500:]}')
        return expect
    require(result.returncode == 0 and '%Warning' not in result.stdout, result.stdout[-900:])
    return [line for line in result.stdout.splitlines() if line.startswith('G17_')]


def record(line):
    return {k: int(v, 16 if k == 'payload' else 10)
            for k, v in (field.split('=') for field in line.split()[1:])}


def run_case(label, image, opts, negatives):
    trace = OUT/(label+'.trace')
    trace.unlink(missing_ok=True)
    common = [f'+IMAGE={image}', f'+LOG={trace}', *opts]
    sim = binary('kernel')
    checker = binary('reference')
    if '+DIFF' in opts:
        launch([checker, *common, '+GENERATE'])
    log = launch([sim, *common])
    require(sum(s.startswith('G17_DRAIN ') for s in log) == 1, label+' drain')
    verified = launch([checker, *common])
    require(len(verified) == 3 and verified[-1].startswith('G17_REFERENCE_PASS '), label+' reference')
    summary = record(verified[-1])
    harts = [record(l) for l in verified[:2]]
    require(log[-1] == 'G17_DRAIN cycles={} retired={},{}'.format(
        summary['cycles'], *(r['records'] if 'records' in r else r['m']+r['s'] for r in harts)), label+' counts')
    results = {'trace_sha256': digest(trace), 'harts': harts, 'memory': summary,
               'image_sha256': digest(image), 'negatives': {}}
    for n in negatives:
        results['negatives'][str(n)] = launch([checker, *common, f'+MUTANT={n}'], MUTATIONS[n])
    print(label, verified[-1], flush=True)
    return results


def collect(obj, tool, jobs):
    snapshot = inputs()
    version = subprocess.check_output([tool, '--version'], text=True).strip()
    config = (obj/'.config').read_text().splitlines()
    for line in ('CONFIG_SMP=y', 'CONFIG_NR_CPUS=2', 'CONFIG_RISCV_BOOT_SPINWAIT=y',
                 'CONFIG_RISCV_ISA_V=y', 'CONFIG_MMU=y', '# CONFIG_BLK_DEV_INITRD is not set'):
        require(line in config, line)
    symbols = json.loads((obj/'symbols.json').read_text())
    # Verify that the guest passed to the loader still matches Image and DTB.
    with tempfile.TemporaryDirectory() as folder:
        d = Path(folder)
        for f in ('arch', 'cpu17.dtb', 'System.map'):
            (d/f).symlink_to(obj/f)
        pack(d)
        for f in ('cpu17.hex', 'symbols.json'):
            require(digest(d/f) == digest(obj/f), 'packed input mismatch '+f)
    names = [f'+{name}={value if name in PCS else value-symbols["_start"]+0x80200000:x}'
             for name, value in symbols.items()]
    raw = dict(cpu=17, linux='6.12.60', linux_sha256=LINUX, verilator=version, symbols=symbols,
               source_hashes=snapshot, artifacts={f: digest(obj/f) for f in FILES},
               toolchain={f: (obj/f).read_text().strip() for f in ('compiler', 'linker', 'dtc')})

    def boot(h):
        return run_case(f'boot{h}', obj/'cpu17.hex', [f'+LEADER={h}', *names], (5, 6) if h == 0 else ())

    with ThreadPoolExecutor(max_workers=min(jobs, 2)) as pool:
        raw['boots'] = list(pool.map(boot, (0, 1)))
    raw['architectural'] = {}
    for seed in SEEDS:
        for delay in DELAYS:
            label = f'diff-{seed}-{delay}'
            raw['architectural'][label] = run_case(
                label, OUT/(label+'.hex'), ['+DIFF', f'+SEED={seed}', f'+DELAY={delay}'],
                (1, 2, 3, 4, 7) if (seed, delay) == (17, 7) else ())
    raw['inherited'] = {}
    for seed in (1, 42):
        log = launch([binary('inherited'), f'+SEED={seed}'])
        require(log[-1] == f'G17_INHERITED_PASS seed={seed} pairs=21', 'workload completion')
        raw['inherited'][str(seed)] = [record(line) for line in log[:-1]]
    require(inputs() == snapshot, 'changed sources')
    return raw


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('build', type=Path)
    parser.add_argument('--verilator', default='verilator')
    parser.add_argument('--jobs', type=int, default=2)
    args = parser.parse_args()
    os.chdir(STAGE)
    archive = OUT/'results.json'
    archive.unlink(missing_ok=True)
    data = collect(args.build.resolve(), args.verilator, args.jobs)
    archive.write_text(json.dumps(data, sort_keys=True, indent=2)+'\n')
    print('G17_COLLECT', archive)
