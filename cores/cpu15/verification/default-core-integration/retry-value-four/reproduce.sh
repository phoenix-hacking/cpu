#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$1")
test ! -e "$out"
mkdir -p "$out/"{healthy,mutant}
# Run from the release-candidate repository root, with this evidence directory installed.
python3 "$here/../../retry-value-validation/generate.py" "$out"
python3 - "$here" "$out" <<'PY'
import hashlib,json,sys
from pathlib import Path
here,out=map(Path,sys.argv[1:])
rows=json.loads((here/'receipt.json').read_text())['ordered_sources']
paths=[]
for kind,n,want in rows:
  p=(out if kind=='generated' else Path.cwd())/n
  assert hashlib.sha256(p.read_bytes()).hexdigest()==want,n
  paths.append(str(p))
(out/'sources.f').write_text('\n'.join(paths)+'\n')
PY
for mode in healthy mutant; do
  flags=(); seeds=(1 42)
  if [[ "$mode" = mutant ]];then flags+=(-DCPU15_RETIRE_INVALID_VALUE_NEGATIVE);seeds=(1);fi
  "${VERILATOR:-verilator}" --binary --timing --assert --coverage-user --output-split-cfuncs 500 --output-groups 16 --output-groups-size 8388608 \
    -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -Wno-PINMISSING \
    -j "${JOBS:-2}" -GWIDTH=4 "${flags[@]}" --top-module cpu15_validate_retire_tb \
    --Mdir "$out/$mode/sim" -o cpu15_validate_retire -f "$out/sources.f" >"$out/$mode/build.log" 2>&1
  for seed in "${seeds[@]}"; do
    rc=0
    (cd "$out/$mode";ulimit -c 0;timeout 60 ./sim/cpu15_validate_retire +SEED="$seed" +verilator+coverage+file+"$out/$mode/seed-$seed.dat") >"$out/$mode/seed-$seed.log" 2>&1 || rc=$?
    printf '%d\n' "$rc" >"$out/$mode/seed-$seed.exit"
  done
done
python3 "$here/verify.py" "$out"
