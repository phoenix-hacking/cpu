"""Bind the independent SV decoder audit to the configuration requirement."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

STAGE = Path(__file__).resolve().parents[1]
ROOT = STAGE.parents[1]
ARCHIVE = STAGE / 'verification/configuration-results.json'
LENGTHS = (128, 256)


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def inputs():
    paths = ['rtl.f', 'geometry.mk', 'tb/cpu16_geometry_tb.sv',
             'verification/configuration.py', *(STAGE / 'rtl.f').read_text().splitlines()]
    return {str((STAGE / path).relative_to(ROOT)):
            hashlib.sha256((STAGE / path).read_bytes()).hexdigest() for path in paths}


def read_logs(verilator):
    record = dict(status='pass', source_hashes=inputs(), runs={}, cells={}, unhit=[],
                  simulator=subprocess.check_output([verilator, '--version'], text=True).strip(),
                  scope='CPU16-V001. Each cell requires all six AVL positions for both the '
                        'encoded type and a reserved-bit variant. No random stimulus.')
    for length in LENGTHS:
        text = (STAGE / f'obj_dir/geometry-{length}/decode.log').read_text()
        require('Verilog $finish' in text and '%Error' not in text and '%Fatal' not in text,
                f'Incomplete decode test for VLEN {length}')
        summaries = re.findall(r'^CPU16_GEOMETRY_PASS .*$', text, re.M)
        require(len(summaries) == 1, 'Missing or duplicated geometry summary')
        record['runs'][str(length)] = summaries[0]
        for line in text.splitlines():
            if not line.startswith('CPU16_AVL_CELL '):
                continue
            match = re.fullmatch(rf'CPU16_AVL_CELL vlen={length} vsew=([0-7]) vlmul=([0-7]) '
                                 r'avl=([01]{6}) reserved=([01]{6})', line)
            require(match, f'Malformed cell {line}')
            e, g, avl, reserved = match.groups()
            key = f'vlen{length}/vsew{e}/vlmul{g}'
            require(key not in record['cells'], f'Duplicate {key}')
            record['cells'][key] = (avl + reserved).count('1')
    record['defined'] = len(record['cells'])
    return record


def validate(record):
    require(record['status'] == 'pass' and record['source_hashes'] == inputs(), 'Stale decoder evidence')
    expected = {f'vlen{length}/vsew{e}/vlmul{g}': 12
                for length in LENGTHS for e in range(8) for g in range(8)}
    require(record['cells'] == expected and record['defined'] == len(expected)
            and record['unhit'] == [], 'Incomplete AVL interaction matrix')
    require(record['runs'] == {
        str(n): f'CPU16_GEOMETRY_PASS vlen={n} configurations=191733 memory=5947392 '
                'legal=1884428 alignment=720896' for n in LENGTHS}, 'Incorrect geometry census')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--record', action='store_true')
    parser.add_argument('--verilator', default='verilator')
    args = parser.parse_args()
    data = read_logs(args.verilator) if args.record else json.loads(ARCHIVE.read_text())
    validate(data)
    if args.record:
        ARCHIVE.write_text(json.dumps(data, indent=2, sort_keys=True)+'\n')
    print('CPU16-V001 verified both VLENs, 128 type groups, 12/12 checked AVL positions per group')
