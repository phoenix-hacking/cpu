"""Run or replay the CPU16 early Linux kernel test. All architectural checks run in SV."""
import argparse
import base64
from hashlib import sha256
import json
import lzma
from pathlib import Path
import re
import resource
import subprocess
import tempfile

import mutants

HERE = Path(__file__).resolve().parent
STAGE = HERE.parents[1]
OBJ = STAGE/'obj_dir'
ARCHIVE = HERE/'results.json'
WIDTHS = (4, 6)
LINUX = 'linux-6.12.60'
TARBALL = 'a63096b2147411d683cecbf87622bb2ff4885bac2b3641d3d4f10250c89cdcf8'
VECTOR_H = 'b44add67d368f5d73ee2e69dcec8b312ab978f47526fcd086f267688b0ea80e7'
HOST = ('ooo.f', *(STAGE/'ooo.f').read_text().splitlines(), 'tb/cpu16_kernel_tb.sv')
CHECKER = 'tb/cpu16_kernel_check.sv'
RECIPE = 'verification/kernel/tests.mk'
PASS = 'K9_CHECK_PASS cells=18 restores=18 dirty_saves=6 skips=12 words=4608 bytes=24576'
VECTORS = 'K9_VECTOR vsize_calls=1 vle8=72 vse8=24 vadd_vi=6'
ARTIFACTS = ('vmlinux', 'arch/riscv/boot/Image', 'cpu16.dtb', '.config', 'System.map', 'cpu16.hex')
SYMBOLS = {'_start', 'start_kernel', 'cpu16_probe', 'cpu16_images', 'cpu16_exception',
           'riscv_v_setup_vsize'}
CASES = ('timer', 'fault', 'yield')
STATES = ('dirty', 'clean', 'off')


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(path):
    return sha256(path.read_bytes()).hexdigest()


def inputs():
    names = (*HOST, CHECKER, RECIPE, *('verification/kernel/'+s for s in
             ('cpu16_probe.c', 'cpu16.dts', 'build.sh', 'boot.sh', 'install.py',
              'image.py', 'mutants.py', 'run.py', 'sweep.sh')))
    return {'cores/cpu16/'+p: digest(STAGE/p) for p in names}


def build_info(folder, width):
    top = 'cpu16_kernel_tb' if width else 'cpu16_kernel_check'
    lines = (folder/f'V{top}__verFiles.dat').read_text().splitlines()
    opts = next(line[3:-1].split() for line in lines if line.startswith('C "'))
    mode = {f'-GWIDTH={width}', 'ooo.f'} if width else {'--coverage-user'}
    require({'--timing', '--assert', '--binary', top} | mode <= set(opts)
            and '-DSYNTHESIS' not in opts, 'Incorrect simulator options')
    stamps = {}
    for line in lines:
        if line.startswith('S '):
            row = line.split(maxsplit=7)
            stamps[line.split('"')[-2]] = int(row[1]), int(row[5])*10**9 + int(row[6])
    for name in HOST if width else (CHECKER,):
        stat = (STAGE/name).stat()
        require(stamps.get(name) == (stat.st_size, stat.st_mtime_ns), 'Rebuild for '+name)


def guest_info(guest):
    tree, obj = guest/LINUX, guest/'build'
    require(digest(tree/'arch/riscv/include/asm/vector.h') == VECTOR_H and
            digest(tree/'init/cpu16_probe.c') == digest(HERE/'cpu16_probe.c'),
            'Vector helpers or test changed')
    config = set((obj/'.config').read_text().splitlines())
    require({'CONFIG_64BIT=y', 'CONFIG_MMU=y', '# CONFIG_SMP is not set', 'CONFIG_RISCV_ISA_V=y',
             'CONFIG_FPU=y', '# CONFIG_BLK_DEV_INITRD is not set'} <= config, 'Kernel configuration')
    return dict(linux=LINUX, tar_sha256=TARBALL, vector_h_sha256=VECTOR_H,
                toolchain={s: (obj/s).read_text().strip() for s in ('compiler', 'linker', 'dtc')},
                symbols=json.loads((obj/'symbols.json').read_text()),
                hashes={s: digest(obj/s) for s in ARTIFACTS})


def run_checker(raw, symbols):
    folder = OBJ/'kernel-check'
    build_info(folder, None)
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp)/'events.raw'
        cov = Path(tmp)/'coverage.dat'
        path.write_bytes(raw)
        proc = subprocess.run([folder/'sim', '+BUFFERS='+symbols['cpu16_images'], f'+LOG={path}',
                               f'+verilator+coverage+file+{cov}'], cwd=STAGE, text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
        require(proc.returncode == 0 and proc.stdout.count('Verilog $finish') == 1,
                'SV replay failed: '+proc.stdout[-500:])
        hits = {}
        prefix = 'cpu16_kernel_check.switched.switches.'
        for line in cov.read_text().splitlines():
            if prefix in line and '\x01t\x02covergroup' in line:
                name, value = line.split('\x01h\x02')[-1].rsplit("' ", 1)
                key = name.removeprefix(prefix)
                require(key not in hits, 'Duplicate bin')
                hits[key] = int(value)
        return dict(observed=[s for s in proc.stdout.splitlines() if s.startswith('K9_')], native=hits)


def collect(guest, simulator):
    info = guest_info(guest)
    runs = {}
    common = None
    for width in WIDTHS:
        folder = OBJ/f'kernel-{width}'
        build_info(folder, width)
        born = max((folder/'sim').stat().st_mtime_ns, (guest/'build/cpu16.hex').stat().st_mtime_ns)
        for name in ('events.raw', 'boot.log'):
            require((folder/name).stat().st_mtime_ns >= born, 'Stale boot evidence')
        log = (folder/'boot.log').read_text()
        require(log.count('Verilog $finish') == 1 and not re.search('%(Error|Fatal)', log),
                'Boot did not finish')
        raw = (folder/'events.raw').read_bytes()
        require(common is None or raw == common, 'Host traces disagree')
        common = raw
        runs[str(width)] = dict(boot=[s for s in log.splitlines() if s.startswith('K9_')],
                                trace_sha256=sha256(raw).hexdigest(), **run_checker(raw, info['symbols']))
    controls = {name: json.loads((OBJ/'kernel-4'/f'{name}.json').read_text()) for name in mutants.FAULTS}
    record = dict(status='pass', simulator=simulator, source_hashes=inputs(), guest=info,
                  runs=runs, controls=controls, unhit=[], seed=0,
                  trace_xz_base64=base64.b64encode(lzma.compress(common)).decode())
    record['cells'] = decode(record)
    record['defined'] = len(record['cells'])
    return record


def check_boot(lines, width, symbols):
    ordered = [s for s in lines if not s.startswith('K9_PROGRESS ')]
    require(len(ordered) == 76, 'Kernel milestone inventory')
    require(re.fullmatch(r'K9_TRAP cycles=\d+ pc=00000000802[0-9a-f]{5} cause=000000000000000c '
                         r'stval=00000000802[0-9a-f]{5} vs=0', ordered[0]), 'Sv39 trampoline')
    require(re.fullmatch('K9_START_KERNEL pc='+symbols['start_kernel']+r' cycles=\d+ s=[1-9]\d*',
                         ordered[1]), 'Missing start_kernel')
    for step in range(18):
        before, restore, trap, end = ordered[2+4*step:6+4*step]
        for n, line in enumerate((before, restore, end), 1):
            require(re.fullmatch(f'K9_MARK id={n*256+step:016x} cycles='+r'\d+', line),
                    'Switch order')
        vs = (3, 2, 0)[step//6]
        cause = (0x8000000000000005, 3 if vs else 2, 9)[step%3]
        require(re.fullmatch(r'K9_TRAP cycles=\d+ pc=ffffffff[0-9a-f]{8} '
                             + f'cause={cause:016x} stval=[0-9a-f]{{16}} vs={vs}', trap),
                'Unexpected supervisor event')
    times = [int(m[1]) for s in lines if (m := re.search(r'cycles=(\d+)', s))]
    require(times == sorted(set(times)) and times[-1] <= 5000000, 'Boot progress')
    require(ordered[-2] == VECTORS, 'Kernel vector execution')
    require(re.fullmatch(f'K9_BOOT_PASS width={width} cycles={times[-1]} machine=16 '
                         r'supervisor=[1-9]\d* high=[1-9]\d* user=0 traps=18 returns=18 transfers=24576',
                         ordered[-1]), 'Kernel completion or user-mode escape')


def decode(record):
    guest = record['guest']
    require(guest['linux'] == LINUX and guest['tar_sha256'] == TARBALL and
            guest['vector_h_sha256'] == VECTOR_H and set(guest['hashes']) == set(ARTIFACTS)
            and all(re.fullmatch('[a-f0-9]{64}', h) for h in guest['hashes'].values()),
            'Kernel identity')
    symbols = guest['symbols']
    require(set(symbols) == SYMBOLS and symbols['_start'] == 'ffffffff80000000'
            and all(re.fullmatch('ffffffff80[0-9a-f]{6}', s) for s in symbols.values()),
            'Kernel symbols')
    require(set(guest['toolchain']) == {'compiler', 'linker', 'dtc'} and
            all(guest['toolchain'].values()), 'Kernel toolchain')
    require(set(record['runs']) == {'4', '6'}, 'Both host widths required')
    raw = unpack(record)
    require(len(raw.splitlines()) == 29311, 'Trace length')
    cells = {}
    for width, run in record['runs'].items():
        require(run['trace_sha256'] == sha256(raw).hexdigest(), 'Trace digest')
        check_boot(run['boot'], width, symbols)
        require(len(run['observed']) == 19 and run['observed'][-1] == PASS, 'Scoreboard totals')
        native = {}
        for step, line in enumerate(run['observed'][:-1]):
            task, state, event = step%2, step//6, step%3
            vs = (3, 2, 0)[state]
            start = 3 if task == 0 else 5
            require(line == f'K9_CELL owner={task} vs={vs} event={event} vstart={start} '
                    f'saved={1024 if vs == 3 else 0}', 'Incomplete interaction')
            native[f'<tasks[{task}],modes[{state}],events[{event}]>'] = 1
            profile = 'e16-vl13' if task else 'e32-vl6'
            cells[f'w{width}/task{task}/{profile}/start{start}/{STATES[state]}/{CASES[event]}'] = 1
        require(run['native'] == native and len(native) == 18, 'Native coverage')
    return cells


def unpack(record):
    blob = base64.b64decode(record['trace_xz_base64'], validate=True)
    decoder = lzma.LZMADecompressor(memlimit=64*1024*1024)
    raw = decoder.decompress(blob, max_length=2*1024*1024)
    require(decoder.eof and not decoder.unused_data, 'Invalid trace container')
    return raw


def validate(record):
    require(record['source_hashes'] == inputs() and record['status'] == 'pass' and
            record['simulator'].startswith('Verilator 5.054 ') and record['seed'] == 0,
            'Stale kernel evidence')
    cells = decode(record)
    require(record['defined'] == len(cells) == 36 and record['cells'] == cells and
            record['unhit'] == [], 'Derived coverage')
    require(set(record['controls']) == set(mutants.FAULTS), 'Mutation inventory')
    for name, marker in mutants.FAULTS.items():
        ctrl = record['controls'][name]
        require(ctrl['image_sha256'] == record['guest']['hashes']['arch/riscv/boot/Image'] and
                ctrl['mutant_sha256'] != ctrl['image_sha256'] and ctrl['before'] != ctrl['after']
                and 'user=0 traps=18 returns=18 transfers=24576' in ctrl['boot']
                and '%Fatal' in ctrl['failure'] and ': '+marker in ctrl['failure'],
                'Wrong first failure '+name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('record', 'validate', 'replay'))
    parser.add_argument('--guest', type=Path)
    parser.add_argument('--verilator', default='verilator')
    args = parser.parse_args()
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    if args.action == 'record':
        if not args.guest:
            parser.error('record requires --guest')
        version = subprocess.check_output([args.verilator, '--version'], text=True).strip()
        record = collect(args.guest.resolve(), version)
    else:
        record = json.loads(ARCHIVE.read_text())
    validate(record)
    if args.action == 'replay':
        replay = run_checker(unpack(record), record['guest']['symbols'])
        for run in record['runs'].values():
            require(all(run[k] == v for k, v in replay.items()), 'Archived trace replay mismatch')
    if args.action == 'record':
        ARCHIVE.write_text(json.dumps(record, sort_keys=True, indent=2)+'\n')
    print('CPU16-V009 kernel only, Linux 6.12.60, two cold boots, 36/36 cells, '
          '9,216 register words, 49,152 byte transfers, two detected guest mutations, zero U-mode')


if __name__ == '__main__':
    main()
