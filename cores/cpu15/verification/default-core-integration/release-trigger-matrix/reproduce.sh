#!/usr/bin/env bash
set -euo pipefail
test "$#" = 2 || { echo 'usage: reproduce.sh EXACT_CANDIDATE FRESH_OUTPUT' >&2; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
root="$(realpath -e "$1")";mkdir -p "$2"; out="$(realpath -e "$2")"
test -z "$(ls -A "$out")"
cd "$root"
v="$(command -v verilator)"
python3 cores/cpu15/verification/policy-trigger/prepare.py "$out"
top=cpu15_policy_trigger_tb
mkdir "$out/recorded"
ulimit -c 0
for w in 4 6;do
 b="$out/w$w"; mkdir -p "$b"
 "$v" --cc --exe --main --timing --assert --coverage-user --output-split-cfuncs 500 --unroll-count 4 --output-groups 16 --output-groups-size 8388608 -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -GWIDTH="$w" -f "$out/policy-trigger-sources.f" --top-module "$top" --Mdir "$b/sim" -o cpu15_policy_trigger >"$b/generate.log" 2>&1
 make -C "$b/sim" -f V"$top".mk -j 2 OPT_FAST=-O0 OPT_SLOW=-O0 'CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384' >"$b/link.log" 2>&1
 for seed in 1 42; do
  p="$out/recorded/$w-$seed"
  rc=0
  timeout 300 stdbuf -oL "$b/sim/cpu15_policy_trigger" +SEED="$seed" +verilator+coverage+file+"$p.dat" >"$p.log" 2>&1 || rc=$?
  printf '%d\n' "$rc" >"$p.exit"
  test "$rc" = 0 || { cat "$p.log" >&2; exit "$rc"; }
 done
done
PYTHONDONTWRITEBYTECODE=1 python3 "$here/verify.py" "$root" "$out"
