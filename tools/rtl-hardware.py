"""Reject simulation constructs and non-static loop bounds in the hardware build."""
import argparse
import os
import tempfile
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SIMULATION = re.compile(
    r'\b(?:initial|final|assert|assume|cover|property|class|rand|time|real|shortreal|'
    r'forever|while|repeat|foreach|fork|wait|casex|force|release)\b|'
    r'\$(?:finish|stop|display|error|fatal|random|urandom|fopen|readmem\w*)\b|#\s*\d')
LOOP = re.compile(r'\bfor\s*\(([^;]*);([^;]*);([^)]*)\)')


def check(text):
    # This is a conservative source convention in addition to elaboration.
    clean = re.sub(r'//[^\n]*|/\*.*?\*/|"(?:[^"\\]|\\.)*"', ' ', text, flags=re.S)
    bad = SIMULATION.search(clean)
    if bad:
        raise ValueError(f"unexpected hardware token {bad.group()}")
    count = 0
    scopes = []
    for loop in LOOP.finditer(clean):
        init, test, step = (s.strip() for s in loop.groups())
        index = re.fullmatch(r'(?:(?:int(?:\s+unsigned)?|integer|genvar)\s+)?(\w+)\s*=\s*(.+)', init)
        if not index:
            raise ValueError(loop.group())
        name = index[1]
        # The prefix check compares lane p against all earlier lanes k.
        # A lower-case bound is legal only inside its enclosing static loop.
        scopes = [(idx, end) for idx, end in scopes if end > loop.start()]
        bounds = [r'\d+', '[A-Z][A-Z_0-9]*', *(idx for idx, _ in scopes)]
        start = '(?:' + '|'.join(bounds) + r')(?:\s*[+-]\s*\d+)?'
        bound = re.fullmatch(rf'{name}\s*([<>])=?\s*{start}', test)
        if not re.fullmatch(start, index[2]) or not bound:
            raise ValueError(f"review loop bounds in {loop.group()}")
        step_op = '++' if bound[1] == '<' else '--'
        if step not in (name + step_op, step_op + name, name + '=' + name + step_op[0] + '1'):
            raise ValueError(f"loop does not advance toward its bound in {loop.group()}")
        block = re.compile(r'\s*begin\b').match(clean, loop.end())
        if block:
            depth = 1
            for delimiter in re.compile(r'\b(begin|end)\b').finditer(clean, block.end()):
                depth += 1 if delimiter[1] == 'begin' else -1
                if depth == 0:
                    scopes.append((name, delimiter.end()))
                    break
        count += 1
    if count != len(re.findall(r'\bfor\s*\(', clean)):
        raise ValueError('unrecognized for loop')
    return count


def mesh_system(stage, verilator, large=False):
    """Check the additional processor and home hierarchy without flattening 16 SMT tiles."""
    name = stage.name
    if large:
        sources = (stage / 'graduation/rtl.f').read_text().splitlines()
        prefix = name + '_smp' if name == 'cpu21' else name
        top, home = prefix + '_platform', prefix + '_full_home'
        if any(not p.startswith(('rtl/', 'graduation/rtl/')) or not p.endswith('.sv') or
               not (stage/p).resolve().is_relative_to(stage) for p in sources):
            raise ValueError('unexpected platform source')
    else:
        sources = (stage / 'system.f').read_text().splitlines()
        if sources.pop() != f'tb/{name}_system_tb.sv' or any(not p.startswith('rtl/') for p in sources):
            raise ValueError(f'unexpected {name} system file list')
        top, home = name + '_system', name + '_home'
    command = [verilator, '-DSYNTHESIS', '--unroll-count', '4', *sources]
    loops = check(subprocess.check_output([*command, '-E', '-P'], cwd=stage, text=True))
    flags = ['-Wall', '-Wno-UNUSEDSIGNAL', '-Wno-UNUSEDPARAM']
    mode = ["-GLARGE=1'b1"] if large else []
    subprocess.run([*command, *flags, '--lint-only', '--top-module', home, *mode], cwd=stage, check=True)
    if not large:
        subprocess.run([*command, *flags, '--lint-only', '--top-module', name + '_processor'], cwd=stage, check=True)
    (stage / 'obj_dir').mkdir(exist_ok=True)
    env = os.environ.copy()
    env['MAKEFILES'] = (env.get('MAKEFILES', '') + ' ' + str(stage/'verification/hierarchy.mk')).strip()
    with tempfile.TemporaryDirectory(dir=stage / 'obj_dir') as tmp:
        subprocess.run([*command, *flags, '--cc', '--hierarchical', '--top-module', top, *mode,
                        '--Mdir', str(Path(tmp).relative_to(stage))], cwd=stage, env=env, check=True)
    print(f'PASS {(top if large else name).upper()} integrated synthesis view, {len(sources)} files, {loops} bounded loops')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cpu', required=True, type=int, choices=range(1, 28))
    parser.add_argument('--verilator', default='verilator')
    opts = parser.parse_args()
    stage = ROOT / 'cores' / f'cpu{opts.cpu:02}'
    if 24 <= opts.cpu <= 27:
        top = f'cpu{opts.cpu}_sync'
        args = [opts.verilator, '-DSYNTHESIS', '-f', 'sync/rtl.f',
                '--replication-limit', '16384', '--unroll-count', '4']
        if opts.cpu == 27:
            top = 'cpu27_system'
            args[3] = 'rtl.f'
            args += ['-f', 'extension.f']
        text = subprocess.check_output([*args, '-E', '-P'], cwd=stage, text=True)
        if opts.cpu in (26, 27):
            # The CRC8 argument is a packed type. Its width is an elaboration constant.
            if text.count('for(int i=$bits(request_t)-1;') != 1:
                raise ValueError('Review CPU26 request CRC width')
            text = text.replace('for(int i=$bits(request_t)-1;', 'for(int i=REQUEST_BITS-1;')
        if opts.cpu in (25, 26):
            # Specialize the single CRC function at its two constant sizes
            # for loop checking only. Elaborate the original HDL below.
            calls = re.findall(r'\bcrc16\s*\((.*)', text)
            sizes = [c.rsplit(',', 1)[-1].split(')')[0].strip() for c in calls[1:]]
            if (len(calls) != 5 or sorted(sizes) != ['40', '40', 'BITS-16', 'BITS-16']
                    or text.count('for(int i=size-1;') != 1):
                raise ValueError('Review CPU25 CRC bounds and call sites')
            for start in ['39', 'BITS-17']:
                loops = check(text.replace('for(int i=size-1;', 'for(int i='+start+';'))
        else:
            loops = check(text)
        (stage / 'obj_dir').mkdir(exist_ok=True)
        env = os.environ.copy()
        env['MAKEFILES'] = (env.get('MAKEFILES', '') + ' ' + str(stage/'verification/hierarchy.mk')).strip()
        with tempfile.TemporaryDirectory(dir=stage/'obj_dir') as tmp:
            subprocess.run([*args, '--cc', '--hierarchical', '--top-module', top,
                            '--Mdir', str(Path(tmp).relative_to(stage))], cwd=stage, env=env, check=True)
        print(f'PASS CPU{opts.cpu} cumulative 64-tile hardware view, {loops} bounded loops, top {top}')
        return
    top = re.search(r'^RTL_TOP := (\w+)', (stage / 'tops.mk').read_text(), re.M)[1]
    command = [opts.verilator, '-DSYNTHESIS', '-f', 'rtl.f']
    if opts.cpu in (15, 17, 18, 19, 22, 23):
        command += ['--unroll-count', '4']
    text = subprocess.check_output([*command, '-E', '-P'], cwd=stage, text=True)
    loops = check(text)
    if opts.cpu in (22, 23):
        flags = ['-Wall', '-Wno-UNUSEDSIGNAL', '-Wno-UNUSEDPARAM']
        subprocess.run([opts.verilator, '-DSYNTHESIS', '--lint-only', *flags,
                        '-f', 'unit.f', '--top-module', 'cpu22_numa'], cwd=stage, check=True)
        (stage / 'obj_dir').mkdir(exist_ok=True)
        env = os.environ.copy()
        env['MAKEFILES'] = (env.get('MAKEFILES', '') + ' ' + str(stage/'verification/hierarchy.mk')).strip()
        with tempfile.TemporaryDirectory(dir=stage / 'obj_dir') as tmp:
            subprocess.run([*command, *flags, '--cc', '--hierarchical', '--top-module', top,
                            '--Mdir', str(Path(tmp).relative_to(stage))], cwd=stage, env=env, check=True)
        print(f'PASS CPU{opts.cpu} integrated 64-tile hardware view, {loops} bounded loops, top {top}')
        return
    # Checker-only taps become unused when assertions are compiled out.
    subprocess.run([*command, '--lint-only', '-Wall', '-Wno-UNUSEDSIGNAL', '-Wno-UNUSEDPARAM',
                    '--top-module', top], cwd=stage, check=True)
    if opts.cpu in (19, 20):
        mesh_system(stage, opts.verilator)
    if opts.cpu in (20, 21):
        mesh_system(stage, opts.verilator, large=True)
    print(f'PASS {stage.name} hardware view, {loops} bounded loops, top {top}')


if __name__ == '__main__':
    main()
