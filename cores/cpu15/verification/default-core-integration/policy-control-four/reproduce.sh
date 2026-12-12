#!/usr/bin/env bash
set -euo pipefail
test "$#" = 2 || { echo 'usage: reproduce.sh EXACT_CHECKOUT FRESH_OUTPUT' >&2; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
root="$(realpath -e "$1")"
mkdir -p "$2"; d="$(realpath -e "$2")"
test -z "$(ls -A "$d")"
v="$(command -v verilator)"
cd "$root"
conf=cores/cpu15/verification/policy-completion/sources.json
ulimit -c 0
for kind in control runahead; do
 b="$d/$kind"; mkdir -p "$b"
 top=$(jq -er --arg type "$kind" '.builds[$type].top' "$conf")
 jq -er --arg type "$kind" '.builds[$type].sources[]' "$conf" > "$b/sources.f"
 "$v" --cc --exe --main --timing --assert --coverage-user --output-split-cfuncs 500 --unroll-count 4 --output-groups 16 --output-groups-size 8388608 -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -GWIDTH=4 -GENTRIES=16 -f "$b/sources.f" --top-module "$top" --Mdir "$b/sim" -o cpu15_policy_four >"$b/generate.log" 2>&1
 make -C "$b/sim" -f V"$top".mk -j 2 OPT_FAST=-O0 OPT_SLOW=-O0 'CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384' >"$b/link.log" 2>&1
 for seed in 1 42; do
  rc=0
  timeout 300 stdbuf -oL "$b/sim/cpu15_policy_four" +SEED="$seed" +verilator+coverage+file+"$b/seed-$seed.dat" >"$b/seed-$seed.log" 2>&1 || rc=$?
  printf '%d\n' "$rc" >"$b/seed-$seed.exit"
  test "$rc" = 0 || { cat "$b/seed-$seed.log" >&2; exit "$rc"; }
 done
done
PYTHONDONTWRITEBYTECODE=1 python3 "$here/verify.py" "$root" "$d"
