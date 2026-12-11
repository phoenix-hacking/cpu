#!/usr/bin/env bash
set -euo pipefail
if (($# != 2)) || [[ $1 != width-four && $1 != fallback-predictive && $1 != fallback-timer ]]; then
  echo "usage: $0 {width-four|fallback-predictive|fallback-timer} OUTPUT_DIRECTORY" >&2
  exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
mode=$1
out=$(realpath -m "$2")
cd "$here/../../../../.."
mkdir -p "$out"
if [[ -e "$out/seed-1.exit" || -e "$out/seed-42.exit" ]]; then
  echo "Use a fresh directory; existing outcomes were left untouched." >&2
  exit 2
fi
python3 "$here/../live-execute/generate-variant.py" "$out"
python3 - "$here" "$out" "$mode" <<'PY'
import hashlib
import json
import sys
from pathlib import Path
here,out=map(Path,sys.argv[1:3])
mode=sys.argv[3]
shared=(here/'../live-execute').resolve()
baseline=(shared/'receipt.json').read_bytes()
delta=json.loads((here/mode/'receipt.json').read_text())
if hashlib.sha256(baseline).hexdigest()!=delta['ordered_input_manifest_sha256']:
    raise SystemExit('Base source manifest identity changed')
base=json.loads(baseline)['ordered_inputs']
if mode in ('fallback-predictive','fallback-timer'):
    assert base[-1][0]=='bench'
    base=base[:-1]+[delta['replacement_bench']]
paths=[]
for kind,name,want in base:
    path={'base':Path(),'generated':out,'bench':shared,'delta_bench':here/mode}[kind]/name
    actual=hashlib.sha256(path.read_bytes()).hexdigest()
    if actual!=want:
        raise SystemExit(f"Source mismatch: {kind}:{name}")
    paths.append(str(path.resolve()))
(out/'sources.f').write_text('\n'.join(paths)+'\n')
PY
args=()
if [[ "$mode" = width-four ]]; then
  top=cpu15_selective_execute_tb
  args+=(-GWIDTH=4)
  checker=verify-width-four.py
elif [[ "$mode" = fallback-timer ]]; then
  top=cpu15_selective_fallback_timer_tb
  checker=verify-fallback-timer.py
else
  top=cpu15_selective_fallback_tb
  checker=verify-fallback.py
fi
"${VERILATOR:-verilator}" --binary --timing --assert --coverage-user \
  --output-split-cfuncs 500 --output-groups 16 --output-groups-size 8388608 \
  -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -Wno-PINMISSING \
  -j "${JOBS:-3}" --top-module "$top" "${args[@]}" --Mdir "$out/sim" \
  -o cpu15_delta -f "$out/sources.f" >"$out/build.log" 2>&1
for seed in 1 42; do
  status=0
  (ulimit -c 0; timeout 60 "$out/sim/cpu15_delta" +SEED="$seed" \
    +verilator+coverage+file+"$out/seed-$seed.dat") >"$out/seed-$seed.log" 2>&1 || status=$?
  printf '%d\n' "$status" >"$out/seed-$seed.exit"
done
python3 "$here/$mode/$checker" "$out"
