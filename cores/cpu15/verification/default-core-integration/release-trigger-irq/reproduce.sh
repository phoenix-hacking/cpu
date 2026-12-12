#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
[[ $# == 2 ]] || { echo 'usage: reproduce.sh EXACT_CANDIDATE OUTPUT_DIR' >&2; exit 2; }
root="$(realpath -e "$1")"; mkdir -p "$2"; d="$(realpath -e "$2")"
[[ -z "$(ls -A "$d")" ]] || { echo 'Output directory must be empty' >&2; exit 2; }
python3 "$here/prepare.py" "$root" "$d"
cd "$root"
v="${VERILATOR:-verilator}"; top=cpu15_policy_trigger_irq_tb
ulimit -c 0
for w in 4 6; do
 b="$d/w$w"; mkdir -p "$b"
 "$v" --cc --exe --main --timing --assert --coverage-user --output-split-cfuncs 500 --unroll-count 4 --output-groups 16 --output-groups-size 8388608 -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -GWIDTH="$w" -f "$d/sources.f" --top-module "$top" --Mdir "$b/sim" -o cpu15_policy_trigger_irq >"$b/generate.log" 2>&1
 make -C "$b/sim" -f V"$top".mk -j 2 OPT_FAST=-O0 OPT_SLOW=-O0 'CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384' >"$b/link.log" 2>&1
 for seed in 1 42; do
  rc=0
  timeout 300 stdbuf -oL "$b/sim/cpu15_policy_trigger_irq" +SEED="$seed" +verilator+coverage+file+"$d/$w-$seed.dat" >"$d/$w-$seed.log" 2>&1 || rc=$?
  printf '%d\n' "$rc" >"$d/$w-$seed.exit"
  [[ "$rc" == 0 ]] || { cat "$d/$w-$seed.log" >&2; exit "$rc"; }
 done
done
python3 "$here/verify.py" "$d"
