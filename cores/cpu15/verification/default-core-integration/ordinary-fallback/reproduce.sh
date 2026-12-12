#!/usr/bin/env bash
set -euo pipefail
if (($# != 1));then echo "usage: $0 OUTPUT_DIRECTORY" >&2;exit 2;fi
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$1")
cd "$here/../../../../.."
mkdir -p "$out/generated"
if [[ -e "$out/seed-1.exit" || -e "$out/seed-42.exit" ]];then echo "Use a fresh directory." >&2;exit 2;fi
python3 "$here/../generate.py" "$out/generated"
python3 - "$here" "$out" <<'PY'
import hashlib,json,sys
from pathlib import Path
here,out=map(Path,sys.argv[1:])
source=here.parents[1]/'selective-plan/execution-deltas/fallback-predictive/cpu15_selective_fallback_tb.sv'
s=source.read_text().replace('cpu15_selective_fallback_tb','cpu15_default_ordinary_fallback_tb').replace('cpu15_selective_policy_core #','cpu15_policy_core #')
bench=out/'generated/cpu15_default_ordinary_fallback_tb.sv'
bench.write_text(s)
receipt=json.loads((here/'receipt.json').read_text())
paths=[]
for kind,name,want in receipt['ordered_inputs']:
    p=(out/'generated' if kind=='candidate' else Path.cwd())/name
    assert hashlib.sha256(p.read_bytes()).hexdigest()==want,name
    paths.append(str(p))
(out/'sources.f').write_text('\n'.join(paths)+'\n')
PY
"${VERILATOR:-verilator}" --binary --timing --assert --coverage-user --output-split-cfuncs 500 --output-groups 16 --output-groups-size 8388608 \
 -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -Wno-PINMISSING -j "${JOBS:-3}" \
 --top-module cpu15_default_ordinary_fallback_tb --Mdir "$out/sim" -o cpu15_ordinary_fallback -f "$out/sources.f" >"$out/build.log" 2>&1
for seed in 1 42;do
 rc=0
 (cd "$out";ulimit -c 0;timeout 60 ./sim/cpu15_ordinary_fallback +SEED="$seed" +verilator+coverage+file+"$out/seed-$seed.dat") >"$out/seed-$seed.log" 2>&1 || rc=$?
 printf '%d\n' "$rc" >"$out/seed-$seed.exit"
done
python3 "$here/verify.py" "$out"
