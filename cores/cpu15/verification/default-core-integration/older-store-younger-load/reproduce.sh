#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
[[ $# == 2 ]] || { echo 'usage: reproduce.sh EXACT_CANDIDATE FRESH_OUTPUT' >&2; exit 2; }
root="$(realpath -e "$1")"; mkdir -p "$2"; d="$(realpath -e "$2")"
[[ -z "$(ls -A "$d")" ]]
v="${VERILATOR:-verilator}"
cd "$root"
python3 cores/cpu15/verification/policy-trigger/prepare.py "$d/nominal"
cp "$d/nominal/policy-trigger-sources.f" "$d/nominal/sources.f"
base="$d/older-control"; mkdir -p "$base"
python3 "$here/../older-store-fence/prepare.py" "$d/nominal" "$base"
python3 "$here/prepare.py" "$base" "$d" 41a5ca9d7bbeb11dbc3d3f8969aa2c22572d8148a6997ddde7f394706f81a076
top=cpu15_older_store_younger_load_tb
ulimit -c 0
for w in 4 6; do
 b="$d/w$w"; mkdir -p "$b"
 "$v" --cc --exe --main --timing --assert --coverage-user --output-split-cfuncs 500 --unroll-count 4 --output-groups 16 --output-groups-size 8388608 -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -GWIDTH="$w" -f "$d/sources.f" --top-module "$top" --Mdir "$b/sim" -o cpu15_older_store_younger_load >"$b/generate.log" 2>&1
 make -C "$b/sim" -f V"$top".mk -j 2 OPT_FAST=-O0 OPT_SLOW=-O0 'CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384' >"$b/link.log" 2>&1
 for seed in 1 42; do
  rc=0
  timeout 300 stdbuf -oL "$b/sim/cpu15_older_store_younger_load" +SEED="$seed" +verilator+coverage+file+"$b/seed-$seed.dat" >"$b/seed-$seed.log" 2>&1 || rc=$?
  printf '%d\n' "$rc" >"$b/seed-$seed.exit"
  [[ "$rc" == 0 ]] || { cat "$b/seed-$seed.log" >&2; exit "$rc"; }
 done
done
PYTHONDONTWRITEBYTECODE=1 python3 "$here/verify.py" "$d"
