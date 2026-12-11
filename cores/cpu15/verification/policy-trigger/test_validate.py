"""Offline rejection checks for the accepted archive; runs no simulator."""
import gzip
from pathlib import Path
import re
import sys
import tempfile

import validate


def reject(fn, match):
    try:
        fn()
    except ValueError as e:
        if not re.search(match, str(e)):
            raise
    else:
        raise AssertionError(f'Archive mutation accepted, expected {match}')


def main(recorded):
    source = Path(recorded)
    expected = validate.inventory(validate.COVERAGE.read_text())
    case = '4-42'
    try:
        native = (source / f'{case}.dat').read_bytes()
    except FileNotFoundError:
        native = gzip.decompress((source / f'{case}.dat.gz').read_bytes())
    log = (source / f'{case}.log').read_text()
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp)
        logs = out / f'{case}.log'
        dat = out / f'{case}.dat'
        code = out / f'{case}.exit'
        result = lambda: validate.check_run(out, 4, 42, expected)
        logs.write_text(log)
        dat.write_bytes(native)
        code.write_text('0\n')
        result()
        code.write_text('124\n')
        reject(result, 'simulation failed')
        code.write_text('0\n')
        reduced, n = re.subn(r'^CPU15_TRIGGER_MATRIX case=11 .+\n', '', log, flags=re.M)
        assert n == 1
        logs.write_text(reduced)
        reject(result, 'missing state-return products')
        wrong, n = re.subn(r'^(CPU15_TRIGGER_MATRIX case=11 .+?notification_state=)0 ',
                           r'\g<1>4 ', log, flags=re.M)
        assert n == 1
        logs.write_text(wrong)
        reject(result, 'invalid physical-return/notification')
        logs.write_text(log)
        illegal = next(line for line in native.split(b'\n') if b'\x01Bt\x02illegal' in line)
        assert illegal.endswith(b"' 0")
        dat.write_bytes(native.replace(illegal, illegal[:-1]+b'1', 1))
        reject(result, 'incorrect hit count')
    print('Policy trigger archive checks: valid evidence accepted, four corruptions rejected')


if __name__ == '__main__':
    main(sys.argv[1])
