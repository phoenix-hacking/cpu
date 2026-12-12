"""Check two independent machine timer deliveries on the standalone CPU15 SMP fixture."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import re
import resource
import subprocess

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
OUTPUT = HERE / 'results.json'
IMAGES = ('nominal', 'bad-signature', 'bad-cause')
CASES = [(w, p, image) for w in (4, 6) for p in range(4) for image in IMAGES]


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def inputs():
    src = (HERE / 'timer.f').read_text().splitlines()
    rtl = (ROOT / 'rtl.f').read_text().splitlines()
    require(src[:len(rtl)] == rtl and len(set(src)) == len(src), 'Standalone file list')
    paths = [ROOT / p for p in src]
    paths.extend([HERE / p for p in ('timer.f', 'timer.hex', 'run.py')])
    paths.append(ROOT / 'verification/linux/platform/boot_timer_harts.S')
    require(all(p.resolve().is_relative_to(ROOT) for p in paths), 'Nonlocal input')
    return {p.relative_to(ROOT).as_posix(): digest(p.read_bytes()) for p in paths}


def images():
    rom = bytes.fromhex((HERE / 'timer.hex').read_text())
    require(len(rom) == 132, 'Unexpected program length')
    result = {'nominal': rom}
    # Replace the handler signature or the expected interrupt cause, never the monitor.
    for name, offset, old, new in [('bad-signature', 92, 0x0071a3b7, 0x0071b3b7),
                                   ('bad-cause', 76, 0x00730313, 0x00830313)]:
        require(rom[offset:offset+4] == old.to_bytes(4, 'little'), name)
        result[name] = rom[:offset] + new.to_bytes(4, 'little') + rom[offset+4:]
    return result


def binary(width):
    return Path(f'obj_dir/timer-{width}/sim')


def build(width, args):
    cmd = [args.verilator, '--binary', '--timing', '--assert', '-Wall', '--unroll-count', '4',
           '-Wno-PINMISSING', '-Wno-PINCONNECTEMPTY', '-Wno-UNUSEDSIGNAL', '-Wno-UNUSEDPARAM',
           '--output-split-cfuncs', '500', '--output-groups', '48', '--output-groups-size',
           '8388608', '-j', str(args.jobs), '-MAKEFLAGS', 'OPT_FAST=-O0 OPT_SLOW=-O0',
           '--top-module', 'cpu15_timer_tb', f'-GWIDTH={width}', '--Mdir', str(binary(width).parent),
           '-o', 'sim', '-f', 'verification/harts/timer.f']
    subprocess.run(cmd, check=True, cwd=ROOT)


def check(key, record):
    width, profile, rom = key
    log = record['log']
    expected = sorted(f'CPU15_INHERITED_PLATFORM_PROFILE profile={profile} width={width} hart={h}'
                      for h in range(2))
    require(sorted(x for x in log if x.startswith('CPU15_')) == expected, key)
    fatal = [x for x in log if '%Fatal:' in x]
    passed = [x for x in log if x.startswith('CHECKED')]
    if rom == 'nominal':
        require(not fatal and record['exit'] == 0 and len(passed) == 1 and
                re.fullmatch(r'CHECKED CPU15_BOOT_HARTS cycles=[1-9]\d* machine_timer_traps=1/1',
                             passed[0]), key)
    else:
        require(not passed and record['exit'] != 0 and len(fatal) == 1 and
                'wrong or duplicate hart signature' in fatal[0], key)


def execute(key):
    width, profile, rom = key
    proc = subprocess.run([str(binary(width)), f'+CPU14_PROFILE={profile}',
                           f'+ROM=obj_dir/timer-{rom}.bin'], cwd=ROOT, timeout=120,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    result = {'log': proc.stdout.splitlines(), 'exit': proc.returncode}
    print(key, result['log'][:3], flush=True)
    check(key, result)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('run', 'execute', 'validate'))
    parser.add_argument('--verilator', default=os.getenv('VERILATOR', 'verilator'))
    parser.add_argument('--jobs', type=int, default=2)
    args = parser.parse_args()
    hashes = inputs()
    roms = images()
    rom_hashes = {k: digest(v) for k, v in roms.items()}
    names = [f'w{w}/profile-{p}/{name}' for w, p, name in CASES]
    if args.action != 'validate':
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
        (ROOT / 'obj_dir').mkdir(exist_ok=True)
        if args.action == 'run':
            for width in (4, 6):
                build(width, args)
        for name, payload in roms.items():
            (ROOT / 'obj_dir' / f'timer-{name}.bin').write_bytes(payload)
        with ThreadPoolExecutor(max_workers=args.jobs) as workers:
            cases = dict(zip(names, workers.map(execute, CASES)))
        data = {'source_sha256': hashes, 'rom_sha256': rom_hashes, 'cases': cases,
                'simulator': subprocess.check_output([args.verilator, '--version'], text=True).strip()}
        OUTPUT.write_text(json.dumps(data, sort_keys=True, indent=2) + '\n')
    data = json.loads(OUTPUT.read_text())
    require(data['source_sha256'] == hashes and data['rom_sha256'] == rom_hashes, 'Stale inputs')
    require(set(data['cases']) == set(names), 'Wrong profile inventory')
    for key, name in zip(CASES, names):
        check(key, data['cases'][name])
    print('CPU15 SMP timer passed, 8 two-hart profiles and 16 rejected firmware controls')


if __name__ == '__main__':
    main()
