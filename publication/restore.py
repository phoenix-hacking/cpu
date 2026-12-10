#!/usr/bin/env python3
"""Restore an explicitly authorized, hash-pinned CPU15 Git bundle.

This helper imports objects to a separate branch. It never updates main.
The authenticated GitHub connector performs the final leased main update.
"""
import hashlib
import json
from pathlib import Path
import subprocess

BASE = Path(__file__).resolve().parent
manifest = json.loads((BASE / 'manifest.json').read_text())
assert manifest['repository'] == 'phoenix-hacking/cpu'
assert manifest['source_base'] == 'bdd61578650cf9d1ec851f48ab702ef744a40572'
assert manifest['target_commit'] == 'bab5944e2eb4ddfe232614ec805f78b1b328a8a3'
assert manifest['sha256'] == '055179aadde56fddaa5ea99b3ad5e1de65b2263d5fffd48648984ad12fc834f0'
assert manifest['import_ref'] == 'refs/heads/cpu15-verified-import-20261210'
output = BASE.parent / 'verified.bundle'
digest = hashlib.sha256()
total = 0
with output.open('wb') as target:
    for index, part in enumerate(manifest['parts']):
        assert part['name'] == f'bundle.{index:04d}.part'
        data = (BASE / part['name']).read_bytes()
        assert len(data) == part['bytes']
        assert hashlib.sha256(data).hexdigest() == part['sha256']
        target.write(data)
        digest.update(data)
        total += len(data)
assert total == manifest['bytes']
assert digest.hexdigest() == manifest['sha256']
subprocess.run(['git', 'bundle', 'verify', str(output)], check=True)
subprocess.run(['git', 'fetch', str(output), manifest['bundle_ref'] + ':' + manifest['import_ref']], check=True)
head = subprocess.check_output(['git', 'rev-parse', manifest['import_ref']], text=True).strip()
assert head == manifest['target_commit']
subprocess.run(['git', 'merge-base', '--is-ancestor', manifest['source_base'], head], check=True)
count = subprocess.check_output(['git', 'rev-list', '--count', manifest['source_base'] + '..' + head], text=True).strip()
assert count == '9'
print('CPU15_VERIFIED_BUNDLE_RESTORED commits=9 target=' + head)
