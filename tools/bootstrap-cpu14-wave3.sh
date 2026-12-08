#!/bin/sh
set -eu
project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$project_dir"
sh tools/bootstrap-cpu14.sh
# Keep the exact upstream release locally so CI does not depend on a download
# endpoint returning a usable archive. Never accept a changed archive checksum.
uvm_archive=third_party/accellera/uvm-2020.3.2.tar.gz
uvm_checksum=4664ac015f23c72106dd785906aa874d70932ea63f74b85de1e32fa5339c15eb
printf '%s  %s\n' "$uvm_checksum" "$uvm_archive" | sha256sum -c -
mkdir -p .tools/uvm
tar -xzf "$uvm_archive" -C .tools/uvm --strip-components=1
python3 - <<'PY'
from pathlib import Path
import tarfile
archive = Path('third_party/accellera/uvm-2020.3.2.tar.gz')
with tarfile.open(archive, 'r:gz') as source:
    count = 0
    for member in source.getmembers():
        if not member.isfile():
            continue
        relative = Path(*Path(member.name).parts[1:])
        if relative.parts and relative.parts[0] == 'src':
            assert (Path('.tools/uvm') / relative).read_bytes() == source.extractfile(member).read(), member.name
            count += 1
    assert count > 0
    print(f'Pinned Accellera UVM 2020.3.2: verified {count} source files')
PY
