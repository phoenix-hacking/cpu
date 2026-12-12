#!/usr/bin/env bash
set -euo pipefail
if (($# != 1)); then echo "usage: $0 OUTPUT_DIRECTORY" >&2;exit 2;fi
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$1")
cd "$here/../../../.."
mkdir -p "$out"
for mode in reissue fallback reissue-four fallback-four; do
  if [[ -e "$out/$mode/seed-1.exit" || -e "$out/$mode/seed-42.exit" ]];then echo "Use a fresh directory." >&2;exit 2;fi
done
python3 "$here/generate.py" "$out/generated"
python3 - "$here" "$out" <<'PY'
import hashlib,json,sys
from pathlib import Path
here,out=map(Path,sys.argv[1:])
for mode,sources in json.loads((here/'receipt.json').read_text())['ordered_inputs'].items():
    paths=[]
    for kind,name,expect in sources:
        p=(out/'generated' if kind=='candidate' else Path.cwd())/name
        assert hashlib.sha256(p.read_bytes()).hexdigest()==expect,name
        paths.append(str(p))
    (out/f'{mode}.f').write_text('\n'.join(paths)+'\n')
PY
for dname in reissue fallback reissue-four fallback-four; do
  d="$out/$dname"; mkdir -p "$d"
  mode="${dname%-four}"; width=6
  if [[ "$dname" == *-four ]];then width=4;fi
  if [[ "$width" == 4 ]];then widths=(-GWIDTH=4);else widths=();fi
  "${VERILATOR:-verilator}" --binary --timing --assert --coverage-user --output-split-cfuncs 500 --output-groups 16 --output-groups-size 8388608 \
    -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -Wno-PINMISSING -j "${JOBS:-3}" \
    --top-module "cpu15_default_${mode}_tb" "${widths[@]}" --Mdir "$d/sim" -o cpu15_default -f "$out/$mode.f" >"$d/build.log" 2>&1
  for n in 1 42;do
    rc=0
    (cd "$d";ulimit -c 0;timeout 60 ./sim/cpu15_default +SEED="$n" +verilator+coverage+file+"$d/seed-$n.dat") >"$d/seed-$n.log" 2>&1 || rc=$?
    printf '%d\n' "$rc" >"$d/seed-$n.exit"
  done
done
python3 "$here/verify.py" "$out"
