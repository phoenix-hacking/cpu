#!/usr/bin/env bash
set -euo pipefail
if (($# != 1)); then echo "usage: $0 OUTPUT_DIRECTORY" >&2; exit 2; fi
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$1")
cd "$here/../../../.."
mkdir -p "$out/"{healthy,mutant}
if [[ -e "$out/healthy/seed-1.exit" || -e "$out/healthy/seed-42.exit" || -e "$out/mutant/seed-1.exit" ]];then
  echo "Use a fresh directory; existing outcomes were left untouched." >&2;exit 2
fi
python3 "$here/generate.py" "$out"
python3 - "$here" "$out" <<'PY'
import hashlib,json,sys
from pathlib import Path
here,out=map(Path,sys.argv[1:])
receipt=json.loads((here/'receipt.json').read_text())
paths=(out/'sources.f').read_text().splitlines()
assert len(paths)==len(receipt['ordered_sources'])
for path,(kind,expected_name,want) in zip(paths,receipt['ordered_sources']):
    p=Path(path)
    relative=p.name if kind=='generated' else (str(p.relative_to(Path.cwd())) if p.is_absolute() else str(p))
    assert relative==expected_name,expected_name
    assert hashlib.sha256(p.read_bytes()).hexdigest()==want,expected_name
PY
for mode in healthy mutant; do
  flags=(); seeds=(1 42)
  if [[ "$mode" = mutant ]];then flags+=(-DCPU15_RETIRE_INVALID_VALUE_NEGATIVE);seeds=(1);fi
  "${VERILATOR:-verilator}" --binary --timing --assert --coverage-user --output-split-cfuncs 500 --output-groups 16 --output-groups-size 8388608 \
    -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -Wno-PINMISSING \
    -j "${JOBS:-3}" "${flags[@]}" --top-module cpu15_validate_retire_tb \
    --Mdir "$out/$mode/sim" -o cpu15_validate_retire -f "$out/sources.f" >"$out/$mode/build.log" 2>&1
  for seed in "${seeds[@]}"; do
    rc=0
    (cd "$out/$mode";ulimit -c 0;timeout 60 ./sim/cpu15_validate_retire +SEED="$seed" +verilator+coverage+file+"$out/$mode/seed-$seed.dat") >"$out/$mode/seed-$seed.log" 2>&1 || rc=$?
    printf '%d\n' "$rc" >"$out/$mode/seed-$seed.exit"
  done
done
python3 "$here/verify.py" "$out"
