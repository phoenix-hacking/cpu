#!/usr/bin/env python3
"""Relocation and rehash-consistent semantic controls for the actual archive."""
import copy
import importlib.util
import json
from pathlib import Path
import tempfile
import zipfile

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('cpu15_adapter_proof', HERE / 'run.py')
proof = importlib.util.module_from_spec(spec)
spec.loader.exec_module(proof)


def main():
    expected = proof.validate()
    certificate = json.loads(proof.CERTIFICATE.read_text())
    with zipfile.ZipFile(proof.ARCHIVE) as source:
        original = {name: source.read(name) for name in source.namelist()}
    accepted = 0
    with tempfile.TemporaryDirectory(prefix='cpu15-adapter-archive-') as name:
        out = Path(name)

        def execute(label, change=None):
            nonlocal accepted
            members = dict(original)
            cert = copy.deepcopy(certificate)
            if change:
                change(members)
            # Restore all outer receipts/hashes so tests reach semantic checks.
            for path in list(members):
                if path.endswith('/result.json'):
                    record = json.loads(members[path])
                    for artifact in record['artifacts']:
                        raw = members[artifact['path']]
                        artifact.update(sha256=proof.digest(raw), bytes=len(raw))
                    for step in record['steps'].values():
                        step['log_sha256'] = proof.digest(members[step['log']])
                    members[path] = (json.dumps(record, sort_keys=True, indent=2) + '\n').encode()
            archive = out / (label + '.zip')
            with zipfile.ZipFile(archive, 'w', zipfile.ZIP_DEFLATED) as target:
                for path, raw in sorted(members.items()):
                    target.writestr(path, raw)
            raw = archive.read_bytes()
            cert['archive'] = {
                'sha256': proof.digest(raw), 'bytes': len(raw),
                'members': {path: {'sha256': proof.digest(raw), 'bytes': len(raw)}
                            for path, raw in members.items()},
            }
            certificate_path = out / (label + '.json')
            certificate_path.write_text(json.dumps(cert))
            try:
                result = proof.validate(certificate_path, archive, proof.ROOT)
            except (proof.EvidenceError, ValueError, KeyError) as error:
                if change is None:
                    raise AssertionError('relocated archive rejected') from error
                print('CPU15_ADAPTER_ARCHIVE_REJECT ' + label + ': ' + str(error))
            else:
                if change is not None:
                    raise AssertionError('corrupted archive accepted: ' + label)
                assert result == expected
                print('CPU15_ADAPTER_ARCHIVE_RELOCATED_PASS')
            accepted += 1

        def receipt_change(field, edit):
            def apply(members):
                path = proof.BUILD + '/adapter-safety/result.json'
                record = json.loads(members[path])
                edit(record[field])
                members[path] = json.dumps(record).encode()
            return apply

        execute('relocated')
        execute('changed-bound', receipt_change('steps', lambda steps:
            steps['safety']['command'].__setitem__(steps['safety']['command'].index('-t') + 1, '11')))
        execute('changed-property', receipt_change('case', lambda case:
            case['assertion_names'].__setitem__(0, 'unqualified_assertion')))

        def cover_change(members):
            path = proof.BUILD + '/adapter-safety/cover.log'
            members[path] = members[path].replace(b'cover_killed_drain', b'cover_not_executed')
        execute('changed-cover', cover_change)

        def mutation_change(members):
            path = proof.BUILD + '/canceled-fill-negative/mutant.sv'
            members[path] += b'\n// unqualified additional mutation\n'
        execute('changed-mutation', mutation_change)
        execute('extra-member', lambda members: members.__setitem__('unqualified.txt', b'extra'))
    print('CPU15_ADAPTER_ARCHIVE_CONTROLS_PASS ' + str(accepted))


if __name__ == '__main__':
    main()
