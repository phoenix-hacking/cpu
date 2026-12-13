#!/usr/bin/env python3
"""Exercise CPU3 archive rejection of missing, duplicated and unrelated results."""
import importlib.util
from pathlib import Path

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('cpu03_backlog', HERE / 'run.py')
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)
positive = (HERE / 'logs/lifetime-positive.log').read_text()
line = next(x for x in positive.splitlines() if x.startswith('CPU03_M_LIFETIME_CELL '))
negative = (HERE / 'logs/lifetime-keep_valid.log').read_text()
rejected = 0
for text, code, control in (
    (positive.replace(line+'\n', '', 1), 0, False),
    (positive + line + '\n', 0, False),
    (positive.replace(line, line.replace('hits=1', 'hits=0'), 1), 0, False),
    ('CPU03_M_LIFETIME_PASS cells=1280 compared=1280 idle_edges=3840\n', 0, False),
    (positive, 1, False),
    (negative, 0, True),
    (negative.replace('M_LIFETIME_CANCEL', 'UNRELATED_FAILURE'), 1, True),
    (negative+'CPU03_M_LIFETIME_PASS\n', 1, True),
    (negative+'[999] %Fatal: other.sv:9: Assertion failed in other: UNRELATED_FAILURE\n', 1, True),
    (negative+'%Error: other.sv:9: unrelated simulator error\n', 1, True),
    ('\n'.join(line for line in negative.splitlines() if '%Error:' not in line), 1, True),
    (negative.replace('Verilog $stop', 'unrelated error'), 1, True),
    (negative+'CPU99_UNRELATED_PASS\n', 1, True),
    (negative+'- other.sv:9: Verilog $finish\n', 1, True),
):
    try:
        runner.parse_lifetime(text, code, control)
    except ValueError:
        rejected += 1
    else:
        raise SystemExit('FAIL: accepted incomplete or unrelated CPU3 evidence')
runner.check()
print(f'PASS CPU3 archive parser: {rejected} adversarial evidence variants rejected')
