#!/usr/bin/env bash
set -euo pipefail
if (($# != 1)); then echo "usage: $0 OUTPUT_DIRECTORY" >&2; exit 2;fi
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$1")
cd "$here/../../../.."
mkdir -p "$out/"{reissue,lock}
for mode in reissue lock;do
  if [[ -e "$out/$mode/seed-1.exit" || -e "$out/$mode/seed-42.exit" ]];then echo "Use a fresh directory" >&2;exit 2;fi
done
python3 "$here/generate.py" "$out/generated"
python3 - "$here" "$out" <<'PY'
import hashlib,json,sys
from pathlib import Path
here,out=map(Path,sys.argv[1:])
manifest=json.loads((here/'receipt.json').read_text())
for mode,entries in manifest['ordered_sources'].items():
    paths=[]
    for kind,name,want in entries:
        p={'repository':Path.cwd(),'generated':out/'generated','fixture':here}[kind]/name
        assert hashlib.sha256(p.read_bytes()).hexdigest()==want,name
        paths.append(str(p))
    (out/f'{mode}.f').write_text('\n'.join(paths)+'\n')
PY
for mode in reissue lock;do
  d="$out/$mode"
  "${VERILATOR:-verilator}" --binary --timing --assert --coverage-user --output-split-cfuncs 500 --output-groups 16 --output-groups-size 8388608 \
    -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -Wno-PINMISSING -j "${JOBS:-3}" \
    --top-module "cpu15_combined_${mode}_tb" --Mdir "$d/sim" -o cpu15_combined -f "$out/$mode.f" >"$d/build.log" 2>&1
  for n in 1 42;do
    rc=0
    (cd "$d";ulimit -c 0;timeout 60 ./sim/cpu15_combined +SEED="$n" +verilator+coverage+file+"$d/seed-$n.dat") >"$d/seed-$n.log" 2>&1 || rc=$?
    printf '%d\n' "$rc" >"$d/seed-$n.exit"
  done
done
python3 "$here/verify.py" "$out"
