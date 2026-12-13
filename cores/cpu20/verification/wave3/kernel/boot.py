"""Run the pinned two-hart guest and the independent SystemVerilog trace checker."""
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
from image import pack

PCS = ('start_kernel', 'smp_callin', 'cpu17_primary', 'cpu17_secondary')
FILES = ('arch/riscv/boot/Image', 'cpu17.dtb', '.config', 'cpu17.hex', 'symbols.json')


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def run(binary, args, fail=None):
    proc = subprocess.run([f'obj_dir/{binary}/sim', *args], stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, text=True, timeout=900)
    if fail:
        fatal = next((line for line in proc.stdout.splitlines() if '%Fatal:' in line), '')
        if proc.returncode == 0 or fail not in fatal:
            raise ValueError(proc.stdout[-1500:])
        return fail
    if proc.returncode or '%Error' in proc.stdout or '%Fatal' in proc.stdout:
        raise ValueError(proc.stdout[-1500:])
    return [s for s in proc.stdout.splitlines() if s.startswith(('A20_VM ', 'G17_DRAIN ', 'G17_KERNEL ',
                                                                'G17_ARCH ', 'G17_REFERENCE_PASS '))]


def measure(image, args, mutations):
    with tempfile.TemporaryDirectory(dir='obj_dir/kernel') as td:
        trace = Path(td)/'events'
        flags = [f'+IMAGE={image}', f'+LOG={trace}', *args]
        if '+DIFF' in args:
            run('reference', [*flags, '+GENERATE'])
        summary = run('kernel', flags)
        checked = run('reference', flags)
        print(*summary, *checked, sep='\n', flush=True)
        faults = [run('reference', [*flags, f'+MUTANT={i}'], tag) for i, tag in mutations]
        return dict(summary=summary, checked=checked, negative=faults, image=digest(image), trace=digest(trace))


def execute(obj):
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        for f in ('arch', 'System.map', 'cpu17.dtb'):
            (folder/f).symlink_to(obj/f)
        pack(folder)
        for f in ('cpu17.hex', 'symbols.json'):
            if digest(folder/f) != digest(obj/f):
                raise ValueError('guest packaging mismatch')
    symbols = json.loads((obj/'symbols.json').read_text())
    opts = [f'+{k}={v if k in PCS else v-symbols["_start"]+0x80200000:x}' for k, v in symbols.items()]
    def elect(h):
        return measure(obj/'cpu17.hex', [f'+LEADER={h}', *opts],
                       [(5,'G17_VECTOR_DATA'),(6,'G17_KERNEL_PRIV')] if h == 0 else [])

    with ThreadPoolExecutor(max_workers=2) as pool:
        boot = list(pool.map(elect, (0, 1)))
    diff = {}
    for seed in (1, 2, 17, 42):
        for delay in (0, 7):
            label = f'{seed}-{delay}'
            diff[label] = measure(Path('obj_dir/kernel')/(label+'.hex'),
                                  ['+DIFF', f'+SEED={seed}', f'+DELAY={delay}'],
                                  [(1,'G17_RETURN_ID'), (2,'G17_RETURN_VALUE'), (3,'G17_ARCH_REGISTER'),
                                   (4,'G17_ACQUIRE'), (7,'G17_FENCED_SB')] if label=='17-7' else [])
    return dict(linux='6.12.60', toolchain={f:(obj/f).read_text().strip() for f in ('compiler','linker','dtc')},
                artifacts={f:digest(obj/f) for f in FILES}, boots=boot, differential=diff)


if __name__ == '__main__':
    results = execute(Path(sys.argv[1]).resolve())
    Path('obj_dir/kernel/linux.json').write_text(json.dumps(results, indent=2, sort_keys=True)+'\n')
