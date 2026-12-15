"""Run the unmodified CPU10 gate against its exact Git tree, even in a tar checkout."""
import gzip
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
TREE = '07c969dd5a7d7f59ad3234f97cb34944f789506a'  # c0f785c after PR #4
PRIOR = '1fd924ec7e247238264f70a9dd11aa8cce7db2699377549cb41872a76e1438a2'


def snapshot():
    packed = (ROOT/'verification/cpu15-16-completion/prior.json.gz').read_bytes()
    if hashlib.sha256(packed).hexdigest() != PRIOR:
        raise ValueError('CPU10 baseline delta changed')
    return json.loads(gzip.decompress(packed))


def main():
    spec = importlib.util.spec_from_file_location('history', ROOT/'tools/cpu10-completion.py')
    old = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(old)
    _, files = old.baseline()
    prior = snapshot()
    files.update(prior['delta'])
    if len(files) != 15767 or old.tree_hash(files) != TREE:
        raise ValueError('CPU10 tree identity')
    # Restore only superseded files. All unchanged inputs must still match
    # the original objects. CI needs neither Git history nor its tool cache.
    with tempfile.TemporaryDirectory() as directory:
        view = Path(directory)
        for name, item in files.items():
            source, dest = ROOT/name, view/name
            dest.parent.mkdir(parents=True, exist_ok=True)
            if name in prior['changed']:
                dest.write_bytes(prior['changed'][name].encode())
                dest.chmod(int(item['mode'], 8) & 0o777)
            else:
                if not source.is_file() or source.is_symlink():
                    raise ValueError('Missing source '+name)
                try:
                    os.link(source, dest)
                except OSError:
                    shutil.copy2(source, dest)
            if old.blob(dest.read_bytes()) != item['git_blob_sha1']:
                raise ValueError('Historical input changed: '+name)
        print('Verified CPU10 tree '+TREE, flush=True)
        subprocess.run([sys.executable,'tools/cpu10-completion.py','check'],cwd=view,check=True)


if __name__=='__main__':
    main()
