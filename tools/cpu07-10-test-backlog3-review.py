#!/usr/bin/env python3
"""Show that publication checks reject re-signed malformed execution logs.

All mutation takes place in temporary directories.  Historical source files,
build receipts and raw results in the repository are never rewritten.
"""
from __future__ import annotations

import copy
import importlib.util
import json
from pathlib import Path
import shutil
import tempfile

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('b3_publication_review', ROOT / 'tools/cpu07-10-backlog3-review.py')
review = importlib.util.module_from_spec(spec)
spec.loader.exec_module(review)


def reposition(text, predicate, before_predicate):
    lines = text.splitlines()
    item = lines.pop(next(i for i, line in enumerate(lines) if predicate(line)))
    index = next(i for i, line in enumerate(lines) if before_predicate(line))
    lines.insert(index, item)
    return '\n'.join(lines) + '\n'


def main():
    controls = demonstrated_regressions = 0
    for cpu, validator, name in review.campaigns():
        original = json.loads((ROOT / name).read_text())
        review.validate(cpu, validator, original)
        with tempfile.TemporaryDirectory(prefix='cpu-b3-publication-') as location:
            sandbox = Path(location)
            for path in set(original['source_hashes']) | set(original['artifact_hashes']):
                target = sandbox / path
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(ROOT / path, target)
            original_root = validator.ROOT
            validator.ROOT = sandbox
            try:
                review.validate(cpu, validator, original)

                def raw_case(index, label, edit, must_reach_new_check=False):
                    nonlocal controls, demonstrated_regressions
                    damaged = copy.deepcopy(original)
                    row = damaged['rows'][index]
                    path = sandbox / row['log']
                    path.write_text(edit(path.read_text()))
                    receipt_path = sandbox / row['receipt']
                    receipt = json.loads(receipt_path.read_text())
                    receipt['log_sha256'] = validator.digest(path)
                    receipt_path.write_text(json.dumps(receipt, indent=2, sort_keys=True) + '\n')
                    damaged['artifact_hashes'] = {
                        path: validator.digest(sandbox / path) for path in damaged['artifact_hashes']}
                    if must_reach_new_check:
                        # Prove this is the newly fixed acceptance hole rather
                        # than a rejection caused by a stale checksum or receipt.
                        validator.validate(cpu, damaged)
                        demonstrated_regressions += 1
                    try:
                        review.validate(cpu, validator, damaged)
                    except (ValueError, OSError, KeyError, TypeError):
                        controls += 1
                    else:
                        raise AssertionError(f'CPU{cpu} publication review accepted {label}')
                    finally:
                        for artifact in original['artifact_hashes']:
                            shutil.copyfile(ROOT / artifact, sandbox / artifact)

                # The old positive parsers only recognized a UVM diagnostic at
                # the beginning of a line. Prefixes must not hide a failing run.
                raw_case(0, 'prefixed positive UVM_ERROR', lambda s: s + 'logger: UVM_ERROR @ 1: unrelated failure\n', True)
                raw_case(0, 'prefixed positive UVM_FATAL', lambda s: s + '[transport] UVM_FATAL @ 2: unrelated failure\n', True)
                raw_case(0, 'unexpected positive error', lambda s: s + 'logger: %Error: unrelated failure\n')
                raw_case(1, 'negative normal finish', lambda s: s + '- injected.sv:1: Verilog $finish\n', True)
                # Predictor and core negative parsers previously accepted these
                # extra errors after their correctly matched expected fatal.
                legacy_hole = validator.SELF != 'tools/cpu08-10-backlog3.py'
                raw_case(1, 'prefixed second negative error', lambda s: s + 'logger: %Error: unrelated failure\n', legacy_hole)
                raw_case(1, 'extra negative UVM_ERROR', lambda s: s + 'UVM_ERROR @ 1: unrelated failure\n', legacy_hole)
                raw_case(1, 'prefixed negative UVM_FATAL', lambda s: s + '[transport] UVM_FATAL @ 2: unrelated failure\n', legacy_hole)
                raw_case(1, 'second negative fatal', lambda s: s + 'logger: %Fatal: unrelated failure\n')
                cell_names, pass_name = review.marker_names(cpu, validator)
                is_cell = lambda line: any(line.startswith(name + ' ') for name in cell_names)
                is_pass = lambda line: line.startswith(pass_name + ' ')
                raw_case(0, 'premature pass summary', lambda s: reposition(s, is_pass, is_cell), True)
                raw_case(0, 'finish precedes observed cells', lambda s: reposition(s, lambda line: 'Verilog $finish' in line, is_cell), True)
                raw_case(0, 'prefixed duplicate pass', lambda s: s + 'logger: ' + next(line for line in s.splitlines() if is_pass(line)) + '\n', True)
                raw_case(0, 'foreign campaign success', lambda s: s + 'CPU99_BACKLOG3_PASS cells=1\n', True)
                raw_case(1, 'hidden negative success', lambda s: s + 'logger: CPU99_BACKLOG3_PASS cells=1\n')
            finally:
                validator.ROOT = original_root
    print(f'PASS CPU7-10 publication adversarial checks={controls} demonstrated_previous_acceptance_holes={demonstrated_regressions}; canonical execution evidence unchanged')


if __name__ == '__main__':
    main()
