#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 1 ]]; then echo "usage: $0 OUTPUT_DIRECTORY" >&2; exit 2; fi
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$1")
cd "$here/../../../.."
mkdir -p "$out"
python3 "$here/prepare.py" "$out"
v=${VERILATOR:-verilator}
ulimit -c 0
for width in 4 6; do
  build="$out/$width"
  "$v" --cc --exe --main --timing --assert --coverage-user \
    --output-split-cfuncs 500 --unroll-count 4 --output-groups 16 --output-groups-size 8388608 \
    -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -GWIDTH="$width" \
    -f "$out/policy-trigger-sources.f" --top-module cpu15_policy_trigger_tb \
    --Mdir "$build" -o policy_trigger >"$out/$width-generate.log" 2>&1
  make -C "$build" -f Vcpu15_policy_trigger_tb.mk -j "${JOBS:-3}" OPT_FAST=-O0 OPT_SLOW=-O0 \
    'CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384' >"$out/$width-link.log" 2>&1
  for seed in 1 42; do
    run="$out/$width-$seed"
    rc=0
    timeout "${WALL_TIMEOUT:-300}" stdbuf -oL "$build/policy_trigger" +SEED="$seed" \
      +verilator+coverage+file+"$run.dat" >"$run.log" 2>&1 || rc=$?
    printf '%s\n' "$rc" >"$run.exit"
  done
done
python3 "$here/validate.py" "$out"
