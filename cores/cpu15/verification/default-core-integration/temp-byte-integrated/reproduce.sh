#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
test "$#" = 2 || { echo 'usage: reproduce.sh EXACT_CANDIDATE OUTPUT_DIR' >&2; exit 2; }
root="$(realpath -e "$1")"
mkdir -p "$2"
d="$(realpath -e "$2")"
test -z "$(ls -A "$d")" || { echo 'Output directory must be empty' >&2; exit 2; }
v="$(command -v verilator)"
base="$d/pollution-source"
python3 "$here/../cache-pollution/prepare.py" "$root" "$base"
python3 "$here/prepare-temp.py" "$base" "$d"
cd "$root"
top=cpu15_temp_byte_integrated_tb
ulimit -c 0
for w in 4 6; do
 b="$d/w$w"
 mkdir -p "$b"
 "$v" --cc --exe --main --timing --assert --coverage-user --output-split-cfuncs 500 --unroll-count 4 --output-groups 16 --output-groups-size 8388608 -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -GWIDTH="$w" -f "$d/sources.f" --top-module "$top" --Mdir "$b/sim" -o cpu15_temp_byte_integrated > "$b/generate.log" 2>&1
 make -C "$b/sim" -f V"$top".mk -j 2 OPT_FAST=-O0 OPT_SLOW=-O0 'CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384' > "$b/link.log" 2>&1
 for seed in 1 42; do
  rc=0
  timeout 300 stdbuf -oL "$b/sim/cpu15_temp_byte_integrated" +SEED="$seed" +TRACE_FILE="$b/seed-$seed.trace" +verilator+coverage+file+"$b/seed-$seed.dat" > "$b/seed-$seed.log" 2>&1 || rc=$?
  printf '%d\n' "$rc" > "$b/seed-$seed.exit"
  test "$rc" = 0 || { cat "$b/seed-$seed.log" >&2; exit "$rc"; }
 done
done
python3 "$here/verify.py" "$d"
# Genuine RTL negative control, only after the healthy verifier completed.
python3 "$here/prepare-negative.py" "$root" "$d"
b="$d/negative-w6"
mkdir -p "$b"
"$v" --cc --exe --main --timing --assert --coverage-user --output-split-cfuncs 500 --unroll-count 4 --output-groups 16 --output-groups-size 8388608 -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -GWIDTH=6 -f "$d/negative-sources.f" --top-module "$top" --Mdir "$b/sim" -o cpu15_temp_byte_negative >"$b/generate.log" 2>&1
make -C "$b/sim" -f V"$top".mk -j 2 OPT_FAST=-O0 OPT_SLOW=-O0 'CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384' >"$b/link.log" 2>&1
rc=0
timeout 300 stdbuf -oL "$b/sim/cpu15_temp_byte_negative" +SEED=1 +TRACE_FILE="$b/seed-1.trace" > "$b/seed-1.log" 2>&1 || rc=$?
printf '%d\n' "$rc" >"$b/seed-1.exit"
test "$rc" = 1 || test "$rc" = 134
grep -E '%Fatal:.*CPU15_TEMP_BYTE_(DECODE|RESULT|MASKS) workload=4 variant=2' "$b/seed-1.log"
! grep -q CPU15_EVAL_PASS "$b/seed-1.log"
