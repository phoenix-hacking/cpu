#!/usr/bin/env bash
set -euo pipefail
if (($# != 1)); then echo "usage: $0 OUTPUT_DIRECTORY" >&2;exit 2;fi
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$1")
cd "$here/../../../../.."
mkdir -p "$out"
test ! -e "$out/checked.exit"
python3 "$here/../generate.py" "$out/generated"
sed -n '/^module cpu15_policy_warm_epoch_guard #(/,$p' "$out/generated/cpu15_policy_core.sv" | sed '/verilator lint_on DECLFILENAME/d' > "$out/cpu15_policy_warm_epoch_guard.sv"
python3 - "$here" "$out" <<'PY'
import hashlib,json,sys
from pathlib import Path
here,out=map(Path,sys.argv[1:])
r=json.loads((here.parent/'receipt.json').read_text())['guard_miter_sha256']
for kind,p,h in r:
    f={'fixture':here,'generated':out,'repository':Path.cwd()}[kind]/p
    assert hashlib.sha256(f.read_bytes()).hexdigest()==h,p
PY
"${VERILATOR:-verilator}" --binary --timing --assert -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY \
  --top-module cpu15_guard_miter_tb -j "${JOBS:-2}" --Mdir "$out/sim" -o cpu15_guard_miter \
  cores/cpu05/rtl/cpu05_pkg.sv cores/cpu15/rtl/runahead_integrated/cpu15_runahead_guard.sv \
  "$out/cpu15_policy_warm_epoch_guard.sv" "$here/cpu15_guard_miter_tb.sv" >"$out/build.log" 2>&1
rc=0; (ulimit -c 0;timeout 30 "$out/sim/cpu15_guard_miter") >"$out/checked.log" 2>&1 || rc=$?
printf '%d\n' "$rc" >"$out/checked.exit"
((rc==0))
grep -x 'CPU15_GUARD_COMPAT_PASS cycles=386 resets=24 recycle=6 stale=24' "$out/checked.log"
