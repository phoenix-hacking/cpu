#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
[[ $# == 2 ]] || { echo 'usage: reproduce.sh EXACT_CANDIDATE FRESH_OUTPUT' >&2; exit 2; }
root="$(realpath -e "$1")"; mkdir -p "$2"; d="$(realpath -e "$2")"
[[ -z "$(ls -A "$d")" ]] || { echo 'Output directory must be empty' >&2; exit 2; }
b="$d/nominal"; v="${VERILATOR:-verilator}"
cd "$root"
python3 cores/cpu15/verification/policy-trigger/prepare.py "$b"
cp "$b/policy-trigger-sources.f" "$b/sources.f"
exec 9>"$d/build.lock"; flock -n 9
test ! -e "$d/seed-1.exit"
python3 "$here/prepare.py" "$root" "$b" "$d"
cd "$root"
top=cpu15_policy_trigger_tb
"$v" --cc --exe --main --timing --assert --coverage-user --output-split-cfuncs 500 --unroll-count 4 --output-groups 16 --output-groups-size 8388608 -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -GWIDTH=6 -f "$d/sources.f" --top-module "$top" --Mdir "$d/sim" -o cpu15_policy_trigger >"$d/generate.log" 2>&1
make -C "$d/sim" -f V"$top".mk -j 2 OPT_FAST=-O0 OPT_SLOW=-O0 'CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384' >"$d/link.log" 2>&1
ulimit -c 0
rc=0
timeout 300 stdbuf -oL "$d/sim/cpu15_policy_trigger" +SEED=1 >"$d/seed-1.log" 2>&1 || rc=$?
printf '%d\n' "$rc" >"$d/seed-1.exit"
PYTHONDONTWRITEBYTECODE=1 python3 "$here/verify.py" "$d"
