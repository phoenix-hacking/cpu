#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
[[ $# == 2 ]] || { echo 'usage: reproduce.sh EXACT_CANDIDATE FRESH_OUTPUT' >&2; exit 2; }
root="$(realpath -e "$1")"; mkdir -p "$2"; d="$(realpath -e "$2")"
[[ -z "$(ls -A "$d")" ]]
v="${VERILATOR:-verilator}"
cd "$root"
ulimit -c 0
for n in healthy mutant; do
 b="$d/$n"; mkdir -p "$b"
 python3 "$here/extract.py" "$root" "$b" > "$b/slice-sha256"
 if [[ "$n" == mutant ]]; then
  python3 - "$b/cpu15_policy_warm_epoch_guard.sv" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]);s=p.read_text();a='assign req_valid_o=local_rst_no&&state_q!=QUIET&&free_slot>=0&&!tag_exhausted_o&&!recycle_hold_q&&core_req_valid_i;'
assert s.count(a)==1
p.write_text(s.replace(a,a.replace('&&!recycle_hold_q',''),1))
PY
 fi
 "$v" --binary --timing --assert -j 2 --top-module cpu15_full_tag_epoch_tb -Wno-TIMESCALEMOD -Wno-WIDTHEXPAND --Mdir "$b/sim" \
  cores/cpu05/rtl/cpu05_pkg.sv "$b/cpu15_policy_warm_epoch_guard.sv" "$here/cpu15_full_tag_epoch_tb.sv" >"$b/build.log" 2>&1
 rc=0
 "$b/sim/Vcpu15_full_tag_epoch_tb" >"$b/run.log" 2>&1 || rc=$?
 printf '%d\n' "$rc" > "$b/run.exit"
done
PYTHONDONTWRITEBYTECODE=1 python3 "$here/verify.py" "$d"
