#!/usr/bin/env bash
set -euo pipefail
if (($# != 1)); then
  echo "usage: $0 OUTPUT_DIRECTORY" >&2
  exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$1")
cd "$here/../../../../.."
mkdir -p "$out"
if [[ -e "$out/seed-1.exit" || -e "$out/seed-42.exit" ]]; then
  echo "Use a fresh directory; existing outcomes were left untouched." >&2
  exit 2
fi
python3 "$here/generate-variant.py" "$out"
python3 - "$here" "$out" <<'PY'
import hashlib
import json
import sys
from pathlib import Path
here,out=map(Path,sys.argv[1:])
receipt=json.loads((here/'receipt.json').read_text())
paths=[]
for source in receipt['ordered_inputs']:
    kind,name,want=source
    path={'base':Path(), 'generated':out, 'bench':here}[kind]/name
    actual=hashlib.sha256(path.read_bytes()).hexdigest()
    if actual != want:
        raise SystemExit(f"Source mismatch: {kind}:{name}")
    paths.append(str(path.resolve()))
(out/'sources.f').write_text('\n'.join(paths)+'\n')
PY
"${VERILATOR:-verilator}" --binary --timing --assert --coverage-user \
  --output-split-cfuncs 500 --output-groups 16 --output-groups-size 8388608 \
  -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -Wno-PINMISSING \
  -j "${JOBS:-3}" --top-module cpu15_selective_execute_tb --Mdir "$out/sim" \
  -o cpu15_selective_execute -f "$out/sources.f" >"$out/build.log" 2>&1
for seed in 1 42; do
  status=0
  (ulimit -c 0; timeout 60 "$out/sim/cpu15_selective_execute" +SEED="$seed" \
    +verilator+coverage+file+"$out/seed-$seed.dat") >"$out/seed-$seed.log" 2>&1 || status=$?
  printf '%d\n' "$status" >"$out/seed-$seed.exit"
done
python3 "$here/verify-execute.py" "$out"
