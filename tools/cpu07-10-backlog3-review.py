#!/usr/bin/env python3
"""Apply publication checks to unchanged CPU7--10 backlog3 execution records.

The original campaign runners, source inventories, binary identities, receipts
and raw logs remain historical execution evidence.  This separate reviewer is
mandatory in the composed coverage gate; it does not pretend that its checks
were part of those earlier simulator runs or assign any additional coverage.
"""
from __future__ import annotations

import argparse
import importlib.util
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
SELF = 'tools/cpu07-10-backlog3-review.py'
TESTS = 'tools/cpu07-10-test-backlog3-review.py'
DOC = 'cores/cpu07/verification/backlog3/publication-review.md'


def load(name):
    spec = importlib.util.spec_from_file_location(
        'b3_publication_' + name.replace('-', '_'), ROOT / 'tools' / (name + '.py'))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def campaigns():
    predictor = load('cpu07-backlog3-predictor')
    backend = load('cpu08-10-backlog3')
    core = load('cpu08-10-backlog3-core')
    yield 7, predictor, 'cores/cpu07/verification/backlog3/results.json'
    for cpu in (8, 9, 10):
        directory = f'cores/cpu{cpu:02}/verification/backlog3/'
        yield cpu, backend, directory + 'results.json'
        yield cpu, core, directory + 'core/results.json'


def marker_names(cpu, validator):
    prefix = f'CPU{cpu:02}_BACKLOG3_'
    if validator.SELF == 'tools/cpu07-backlog3-predictor.py':
        return {prefix + 'PREDICTOR_CELL'}, prefix + 'PREDICTOR_PASS'
    if validator.SELF == 'tools/cpu08-10-backlog3-core.py':
        return {prefix + 'CORE_CELL', prefix + 'RESET_CORE_CELL'}, prefix + 'CORE_PASS'
    if validator.SELF == 'tools/cpu08-10-backlog3.py':
        return {prefix + 'CELL'}, prefix + 'PASS'
    raise ValueError('unrecognized backlog3 campaign reviewer')


def review_log(cpu, validator, row, text):
    """Reject hidden errors and success markers outside their real event order.

    Native validators establish exact cells, commands, source/binary identity
    and the expected diagnostic location.  These checks deliberately inspect
    diagnostic tokens anywhere in a line, including timestamp/logger prefixes.
    """
    if re.search(r'\bUVM_(?:ERROR|FATAL)\b', text):
        raise ValueError('unexpected UVM error/fatal in archived execution')
    cell_names, pass_name = marker_names(cpu, validator)
    marker_pattern = r'CPU\d+_BACKLOG3_(?:[A-Z_]*_)?(?:CELL|PASS)\b'
    markers = list(re.finditer(marker_pattern, text))
    finishes = list(re.finditer(r'^-[^\n]*: Verilog \$finish\s*$', text, re.M))
    for match in markers:
        if match.start() != 0 and text[match.start() - 1] != '\n':
            raise ValueError('prefixed or hidden campaign marker')
        if match.group() not in cell_names | {pass_name}:
            raise ValueError('foreign campaign marker in execution log')

    if row['diagnostic'] is not None:
        if text.count('%Fatal:') != 1 or text.count('%Error:') != 1:
            raise ValueError('negative contains an additional or missing diagnostic')
        if markers or finishes or 'Verilog $finish' in text:
            raise ValueError('negative contains functional coverage or normal completion')
        if text.index('%Fatal:') >= text.index('%Error:'):
            raise ValueError('expected fatal and matching stop are out of order')
        return

    if '%Fatal:' in text or '%Error:' in text:
        raise ValueError('positive contains an error or fatal')
    passes = [match for match in markers if match.group() == pass_name]
    cells = [match for match in markers if match.group() in cell_names]
    if len(passes) != 1 or len(finishes) != 1 or not cells:
        raise ValueError('positive lacks unique summary/finish or observed cells')
    if not cells[-1].start() < passes[0].start() < finishes[0].start():
        raise ValueError('cells, success summary and normal finish are out of order')


def validate(cpu, validator, record):
    """Recheck native provenance first, then the independent publication rules."""
    validator.validate(cpu, record)
    for row in record['rows']:
        review_log(cpu, validator, row, (validator.ROOT / row['log']).read_text())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=('check',))
    parser.parse_args()
    rows = cells = count = 0
    for cpu, validator, name in campaigns():
        record = json.loads((ROOT / name).read_text())
        validate(cpu, validator, record)
        rows += len(record['rows'])
        cells += record['defined']
        count += 1
    print(f'PASS CPU7-10 backlog3 publication review campaigns={count} runs={rows} existing_cells={cells}; no new simulation or coverage')


if __name__ == '__main__':
    main()
