#!/usr/bin/env bash
set -euo pipefail
if (($# != 1)); then echo "usage: $0 OUTPUT_DIRECTORY" >&2; exit 2; fi
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$1")
cd "$here/../../../../.."
mkdir -p "$out"
if [[ -e "$out/safe.exit" || -e "$out/wrap.exit" ]]; then
  echo "Use a fresh directory; existing outcomes were left untouched." >&2;exit 2
fi
python3 "$here/../generate.py" cores/cpu15/rtl/runahead_integrated/cpu15_runahead_guard.sv "$out/cpu15_lifetime_guard.sv"
python3 "$here/generate-near-max.py" "$out/cpu15_lifetime_guard.sv" "$here/../cpu15_lifetime_tb.sv" "$out"
python3 - "$here" "$out" <<'PY'
import hashlib,json,sys
from pathlib import Path
here,out=map(Path,sys.argv[1:])
manifest=json.loads((here/'receipt.json').read_text())
def digest(p):return hashlib.sha256(p.read_bytes()).hexdigest()
base=here.parent/'receipt.json'
assert digest(base)==manifest['base_receipt_sha256']
for path,expected in json.loads(base.read_text())['source_hashes'].items():
    assert digest(Path(path))==expected,path
for path,expected in manifest['generated_hashes'].items():
    assert digest(out/path)==expected,path
PY
for spec in safe wrap; do
  fault=0; if [[ "$spec" = wrap ]];then fault=1;fi
  "${VERILATOR:-verilator}" --binary --timing --assert -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PROCASSINIT -Wno-PINCONNECTEMPTY \
    --top-module cpu15_lifetime_near_max_tb "-GUNSAFE_WRAP=1'b${fault}" -j "${JOBS:-2}" \
    --Mdir "$out/sim-$spec" -o cpu15_lifetime cores/cpu05/rtl/cpu05_pkg.sv \
    "$out/cpu15_lifetime_near_max_guard.sv" "$out/cpu15_lifetime_near_max_tb.sv" >"$out/$spec.build.log" 2>&1
  rc=0
  (ulimit -c 0; timeout 30 "$out/sim-$spec/cpu15_lifetime") >"$out/$spec.raw.log" 2>&1 || rc=$?
  printf '%d\n' "$rc" >"$out/$spec.exit"
  if [[ "$spec" = wrap ]]; then
    sed -n -e '/^CPU15_LIFETIME_LAST/p' -e 's/^\[[0-9]*\] %Fatal: .*cpu15_lifetime_near_max_tb.sv:\([0-9]*\): \(Assertion failed in cpu15_lifetime_near_max_tb.require: CPU15_LIFETIME_NO_WRAP_OR_ACK .*\)$/FATAL cpu15_lifetime_near_max_tb.sv:\1: \2/p' "$out/$spec.raw.log" >"$out/$spec.log"
  else
    grep '^CPU15_LIFETIME_' "$out/$spec.raw.log" >"$out/$spec.log"
  fi
done
python3 "$here/verify.py" "$out"
