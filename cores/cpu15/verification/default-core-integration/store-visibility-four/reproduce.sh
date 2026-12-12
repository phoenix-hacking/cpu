#!/usr/bin/env bash
set -euo pipefail
if (($# != 1)); then echo "usage: $0 OUTPUT_DIRECTORY" >&2;exit 2;fi
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$1")
cd "$here/../../../../.."
mkdir -p "$out/"{healthy,mutant,generated}
if [[ -e "$out/healthy/seed-1.exit" || -e "$out/healthy/seed-42.exit" || -e "$out/mutant/seed-1.exit" ]];then
  echo "Use a fresh output directory." >&2;exit 2
fi
python3 "$here/../generate.py" "$out/generated"
python3 "$here/../store-visibility/generate.py" "$out/generated" "$out/generated"
python3 - "$here" "$out" <<'PY'
import hashlib,json,sys
from pathlib import Path
here,out=map(Path,sys.argv[1:])
r=json.loads((here/'receipt.json').read_text())
paths=[]
for kind,name,sha in r['ordered_inputs']:
    p=(out/'generated' if kind=='generated' else Path.cwd())/name
    assert hashlib.sha256(p.read_bytes()).hexdigest()==sha,name
    paths.append(str(p))
(out/'sources.f').write_text('\n'.join(paths)+'\n')
PY
for mode in healthy mutant;do
 d="$out/$mode"; flags=(); seeds=(1 42)
 if [[ "$mode" = mutant ]];then flags+=(-DCPU15_STORE_VISIBILITY_NEGATIVE);seeds=(1);fi
 "${VERILATOR:-verilator}" --binary --timing --assert --coverage-user --output-split-cfuncs 500 --output-groups 16 --output-groups-size 8388608 \
 -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -Wno-PINMISSING -j "${JOBS:-2}" -GWIDTH=4 "${flags[@]}" \
 --top-module cpu15_store_visibility_tb --Mdir "$d/sim" -o cpu15_store_visibility -f "$out/sources.f" >"$d/build.log" 2>&1
 for seed in "${seeds[@]}";do
  rc=0
  (cd "$d";ulimit -c 0;timeout 60 ./sim/cpu15_store_visibility +SEED="$seed" +verilator+coverage+file+"$d/seed-$seed.dat") >"$d/seed-$seed.log" 2>&1 || rc=$?
  printf '%d\n' "$rc" >"$d/seed-$seed.exit"
 done
done
python3 "$here/verify.py" "$out"
