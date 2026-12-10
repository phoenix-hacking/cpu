#!/usr/bin/env python3
"""Focused semantic corruption checks for the consumer campaign's receipts."""
import copy
import hashlib
import importlib.util
import json
from pathlib import Path
import zipfile

BASE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('cpu15_prediction_validator', BASE / 'run.py')
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)


def unsupported_scope(record):
    record['scope'] = 'unsupported_whole_stage_claim'


def assertions_removed(record):
    build = record['builds'][0]
    build['identity']['generate_command'].remove('--assert')
    build['generate']['command'].remove('--assert')


def linker_changed(record):
    build = record['builds'][0]
    for command in (build['identity']['link_command'], build['link']['command']):
        command[command.index('CXX=/usr/bin/g++')] = 'CXX=/usr/bin/false'


def swapped_binary(record):
    healthy, mutated = record['builds']
    healthy['binary'] = mutated['binary']
    healthy['binary_sha256'] = mutated['binary_sha256']


def wrong_execution_binary(record):
    record['outcomes'][0]['execution']['command'][0] = record['outcomes'][2]['execution']['command'][0]


def main():
    runner.validate()
    original = runner.read(runner.EVIDENCE)
    with zipfile.ZipFile(runner.ARCHIVE) as archive:
        original_files = {name: archive.read(name) for name in archive.namelist()}
    controls = (
        ('unsupported_scope', unsupported_scope, 'Source or scoped status mismatch'),
        ('assertions_removed', assertions_removed, 'Build commands differ'),
        ('linker_changed', linker_changed, 'Build commands differ'),
        ('swapped_binary', swapped_binary, 'Build binary path is not bound'),
        ('wrong_execution_binary', wrong_execution_binary, 'Execution command differs'),
    )
    for label, mutate, expected in controls:
        record = copy.deepcopy(original)
        files = dict(original_files)
        mutate(record)
        # Keep duplicate receipts and every member digest internally consistent.
        # Rejection must come from the semantic contract, not stale checksums.
        for build in record['builds']:
            path = 'build/cpu15-prediction-completion/' + build['variant'] + '-build.json'
            files[path] = (json.dumps(build, indent=2, sort_keys=True) + '\n').encode()
        record['archive']['members'] = {
            name: {'sha256': hashlib.sha256(data).hexdigest(), 'bytes': len(data)}
            for name, data in files.items()
        }
        try:
            runner.validate_record(record, files)
        except ValueError as exc:
            if expected not in str(exc):
                raise AssertionError(label + ' rejected for an unrelated reason: ' + str(exc)) from exc
            print('CPU15_PC_VALIDATOR_REJECT ' + label)
        else:
            raise AssertionError('Validator accepted corrupted qualification: ' + label)
    print('CPU15_PC_VALIDATOR_PASS controls=' + str(len(controls)))


if __name__ == '__main__':
    main()
