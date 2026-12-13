#!/usr/bin/env python3
"""The CPU1 archive parser must reject incomplete or misleading evidence."""
import importlib.util
from pathlib import Path

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('cpu01_backlog', HERE / 'run.py')
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)
positive = (HERE / 'logs/delay-0.log').read_text()
line = next(x for x in positive.splitlines() if x.startswith('CPU01_CELL '))
negative = (HERE / 'logs/CORRUPT_X0_OBSERVATION.log').read_text()
rejected = 0
for text, code, control in (
    (positive.replace(line+'\n', '', 1), 0, None),
    (positive + line + '\n', 0, None),
    (positive.replace(line, line.rsplit('=',1)[0]+'=0', 1), 0, None),
    ('CPU01_CONTRACT_PASS zero=169 illegal_cells=99 illegal_trials=49653 fences=2063 compared=209434 data=15208\n', 0, None),
    (positive, 1, None),
    (negative, 0, 'CORRUPT_X0_OBSERVATION'),
    (negative.replace('CONTRACT_RETIRE', 'UNRELATED_FAILURE'), 1, 'CORRUPT_X0_OBSERVATION'),
    (negative+'CPU01_CONTRACT_PASS\n', 1, 'CORRUPT_X0_OBSERVATION'),
    (negative+'[999] %Fatal: other.sv:9: Assertion failed in other: UNRELATED_FAILURE\n', 1, 'CORRUPT_X0_OBSERVATION'),
    (negative+'%Error: other.sv:9: unrelated simulator error\n', 1, 'CORRUPT_X0_OBSERVATION'),
    ('\n'.join(line for line in negative.splitlines() if '%Error:' not in line), 1, 'CORRUPT_X0_OBSERVATION'),
    (negative.replace('Verilog $stop', 'unrelated error'), 1, 'CORRUPT_X0_OBSERVATION'),
    (negative+'CPU99_UNRELATED_PASS\n', 1, 'CORRUPT_X0_OBSERVATION'),
    (negative+'- other.sv:9: Verilog $finish\n', 1, 'CORRUPT_X0_OBSERVATION'),
):
    try:
        runner.parse(text, code, control)
    except ValueError:
        rejected += 1
    else:
        raise SystemExit('FAIL: accepted incomplete or unrelated CPU1 evidence')
runner.check()
print(f'PASS CPU1 archive parser: {rejected} adversarial evidence variants rejected')
