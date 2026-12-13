"""Reject simulation constructs and non-static loop bounds in the hardware build."""
import argparse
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
        if step not in (name + step_op, step_op + name):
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cpu', required=True, type=int, choices=range(1, 19))
    parser.add_argument('--verilator', default='verilator')
    opts = parser.parse_args()
    stage = ROOT / 'cores' / f'cpu{opts.cpu:02}'
    top = re.search(r'^RTL_TOP := (\w+)', (stage / 'tops.mk').read_text(), re.M)[1]
    command = [opts.verilator, '-DSYNTHESIS', '-f', 'rtl.f']
    if opts.cpu in (15, 17, 18):
        command += ['--unroll-count', '4']
    text = subprocess.check_output([*command, '-E', '-P'], cwd=stage, text=True)
    loops = check(text)
    # Checker-only taps become unused when assertions are compiled out.
    subprocess.run([*command, '--lint-only', '-Wall', '-Wno-UNUSEDSIGNAL', '-Wno-UNUSEDPARAM',
                    '--top-module', top], cwd=stage, check=True)
    print(f'PASS {stage.name} hardware view, {loops} bounded loops, top {top}')


if __name__ == '__main__':
    main()
