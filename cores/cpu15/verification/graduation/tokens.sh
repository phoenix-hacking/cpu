#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
ulimit -c 0
for w in "${@:-6}"; do
  d=obj_dir/graduation/tokens-$w
  mkdir -p "$d"
  verilator --binary --timing --assert -DSYNTHESIS --unroll-count 4 -Wall \
    -Wno-MULTIDRIVEN -Wno-PINMISSING -Wno-PINCONNECTEMPTY -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
    --output-split-cfuncs 500 --output-groups 48 --output-groups-size 8388608 \
    -j "${JOBS:-2}" -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' -GWIDTH="$w" \
    --top-module cpu15_token_tb --Mdir "$d" -o sim -f rtl.f \
    verification/graduation/cpu15_token_tb.sv > "$d/build.log" 2>&1 || { tail -20 "$d/build.log"; exit 1; }
  "$d/sim" > "$d/run.log" 2>&1 || { tail -20 "$d/run.log"; exit 1; }
  grep -F "CPU15_TOKEN_PASS width=$w " "$d/run.log"
done
