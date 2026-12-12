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
python3 "$here/prepare.py" "$root" "$d/nominal" "$d"
top=cpu15_squash_training_four_tb
ulimit -c 0
for mode in healthy mutant; do
 b="$d/$mode"; mkdir -p "$b"; seeds=(1 42); list=sources.f; check=healthy
 if [[ "$mode" == mutant ]]; then seeds=(1); list=mutant.f; check=negative; fi
 "$v" --cc --exe --main --timing --assert --coverage-user --output-split-cfuncs 500 --unroll-count 4 --output-groups 16 --output-groups-size 8388608 -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -GWIDTH=4 -f "$d/$list" --top-module "$top" --Mdir "$b/sim" -o cpu15_squash_training_four >"$b/generate.log" 2>&1
 make -C "$b/sim" -f V"$top".mk -j 2 OPT_FAST=-O0 OPT_SLOW=-O0 'CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384' >"$b/link.log" 2>&1
 for seed in "${seeds[@]}"; do
  rc=0
  timeout 300 stdbuf -oL "$b/sim/cpu15_squash_training_four" +SEED="$seed" +verilator+coverage+file+"$b/seed-$seed.dat" >"$b/seed-$seed.log" 2>&1 || rc=$?
  printf '%d\n' "$rc" >"$b/seed-$seed.exit"
 done
 PYTHONDONTWRITEBYTECODE=1 python3 "$here/verify.py" "$b" "$check"
done
