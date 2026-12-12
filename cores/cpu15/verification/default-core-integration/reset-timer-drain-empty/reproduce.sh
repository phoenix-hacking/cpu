#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
test "$#" = 2 || { echo 'usage: reproduce.sh EXACT_CANDIDATE OUTPUT_DIR' >&2; exit 2; }
root="$(realpath -e "$1")"
mkdir -p "$2"
d="$(realpath -e "$2")"
test -z "$(ls -A "$d")" || { echo 'Output directory must be empty' >&2; exit 2; }
v="$(command -v verilator)"
base="$d/trigger-setup"
python3 "$here/../reset-timer-trigger/prepare.py" "$root" "$base"
hold="$d/hold-setup"
python3 "$here/../reset-timer-level/prepare-hold.py" "$base" "$hold"
restore="$d/restore-setup"
python3 "$here/../reset-timer-restore/prepare-restore.py" "$hold" "$restore"
early="$d/early-setup"
python3 "$here/../reset-timer-entry-explore/prepare-early.py" "$restore" "$early"
entry="$d/entry-setup"
python3 "$here/../reset-timer-entry-empty/prepare.py" "$early" "$entry"
explore="$d/explore-setup"
python3 "$here/../reset-timer-explore-empty/prepare.py" "$entry" "$explore"
python3 "$here/prepare.py" "$explore" "$d"
cd "$root"
top=cpu15_reset_timer_drain_empty_tb
ulimit -c 0
for w in 4 6; do
 b="$d/w$w"
 mkdir -p "$b"
 "$v" --cc --exe --main --timing --assert --coverage-user --output-split-cfuncs 500 --unroll-count 4 --output-groups 16 --output-groups-size 8388608 -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -GWIDTH="$w" -f "$d/sources.f" --top-module "$top" --Mdir "$b/sim" -o "$top" > "$b/generate.log" 2>&1
 make -C "$b/sim" -f V"$top".mk -j 2 OPT_FAST=-O0 OPT_SLOW=-O0 'CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384' > "$b/link.log" 2>&1
 for seed in 1 42; do
  rc=0
  timeout 300 stdbuf -oL "$b/sim/$top" +SEED="$seed" +verilator+coverage+file+"$b/seed-$seed.dat" > "$b/seed-$seed.log" 2>&1 || rc=$?
  printf '%d\n' "$rc" > "$b/seed-$seed.exit"
  test "$rc" = 0 || { cat "$b/seed-$seed.log" >&2; exit "$rc"; }
 done
done
python3 "$here/verify.py" "$d"
