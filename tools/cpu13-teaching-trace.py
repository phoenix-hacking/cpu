#!/usr/bin/env python3
"""Extract an annotated teaching trace from the preserved real solver witness.

This reads VCD observations only; it does not model processor behavior or
substitute for the source-bound formal qualification campaign.
"""
from __future__ import annotations

import argparse
import gzip
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FOLDER = ROOT / 'cores/cpu13/verification/teaching'
PREFIX = 'cpu13_formal_fusion_backend.'
SIGNALS = ('cycle', 'rst_n', 'dispatch_valid', 'single_step', 'commit_ready',
           'alive', 'operations', 'pair_count', 'first_retired',
           'second_retired', 'retired_count', 'retired_tokens',
           'first_raw', 'second_raw', 'expected_first', 'expected_second',
           'formal_cover')


def extract(raw: bytes) -> list[dict]:
    scope, symbols, values, rows = [], {}, {}, []
    time_ns = None
    definitions = True

    def sample() -> None:
        if time_ns is None or time_ns % 10 or set(values) != set(SIGNALS):
            return
        row = {'time_ns': time_ns, **values}
        for name in ('first_raw', 'second_raw'):
            row[name] = f'0x{values[name]:08x}'
        for name in ('expected_first', 'expected_second'):
            row[name] = f'0x{values[name]:016x}'
        row['first_retire_token'] = values['retired_tokens'] >> 64
        row['second_retire_token'] = values['retired_tokens'] & ((1 << 64) - 1)
        del row['retired_tokens']
        rows.append(row)

    for line in raw.decode().splitlines():
        if definitions:
            parts = line.split()
            if line.startswith('$scope'):
                scope.append(parts[2])
            elif line.startswith('$upscope'):
                scope.pop()
            elif line.startswith('$var'):
                full = '.'.join([*scope, parts[4]])
                if full.startswith(PREFIX) and full[len(PREFIX):] in SIGNALS:
                    symbols[parts[3]] = full[len(PREFIX):]
            elif line.startswith('$enddefinitions'):
                definitions = False
            continue
        if line.startswith('#'):
            sample()
            time_ns = int(line[1:])
        elif line.startswith('b'):
            bits, symbol = line[1:].split()
            if symbol in symbols:
                if set(bits) - {'0', '1'}:
                    raise ValueError('unknown value in selected solver observation')
                values[symbols[symbol]] = int(bits, 2)
        elif line and line[0] in '01' and line[1:] in symbols:
            values[symbols[line[1:]]] = int(line[0])
    sample()
    if set(symbols.values()) != set(SIGNALS) or not rows:
        raise ValueError('teaching witness omits a selected public observation')
    if not any(r['single_step'] and r['first_retire_token'] == 1 and
               r['second_retire_token'] == 0 and r['formal_cover'] & 8
               for r in rows):
        raise ValueError('actual late-step first-boundary cover is absent')
    return rows


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    path = FOLDER / 'fusion-late-step.vcd.gz'
    origin = json.loads((FOLDER / 'origin.json').read_text())
    raw = gzip.decompress(path.read_bytes())
    digest = hashlib.sha256(raw).hexdigest()
    if digest != origin['witness_sha256']:
        raise ValueError('preserved witness differs from its original formal record')
    result = {'schema_version': 1, 'cpu': 13,
              'kind': 'observed_formal_teaching_trace',
              'origin': origin, 'rows': extract(raw),
              'scope': 'One real bounded cover witness; not a new proof or a full program trace.'}
    target = FOLDER / 'fusion-late-step.json'
    if args.check:
        if json.loads(target.read_text()) != result:
            raise ValueError('annotated data differs from the raw solver witness')
    else:
        target.write_text(json.dumps(result, indent=2) + '\n')
    print(f'PASS CPU13 teaching trace: {len(result["rows"])} observed states')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
