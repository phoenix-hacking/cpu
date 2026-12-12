#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
[[ $# == 2 ]] || { echo 'usage: reproduce.sh EXACT_CANDIDATE OUTPUT_DIR' >&2; exit 2; }
root="$(realpath -e "$1")"; mkdir -p "$2"; d="$(realpath -e "$2")"
v="${VERILATOR:-verilator}"
cd "$root"
m=cores/cpu15/verification/policy-uvm/sources.json
jq -er '.builds["consumers-6"].sources[]' "$m" > "$d/sources.f"
top="$(jq -er '.builds["consumers-6"].top' "$m")"
exec 9>"$d/build.lock"; flock -n 9
test ! -e "$d/seed-1.exit" || { echo 'Existing run is preserved'; exit 5; }
"$v" --cc --exe --main --timing --assert --coverage-user --output-split-cfuncs 500 --unroll-count 4 --output-groups 32 --output-groups-size 8388608 -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -GWIDTH=4 -f "$d/sources.f" --top-module "$top" --Mdir "$d/sim" -o simulator >"$d/generate.log" 2>&1
make -C "$d/sim" -f V"$top".mk -j 2 OPT_FAST=-O0 OPT_SLOW=-O0 'CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384' >"$d/link.log" 2>&1
ulimit -c 0
for seed in 1 42; do
 rc=0
 timeout 300 stdbuf -oL "$d/sim/simulator" +SEED="$seed" +verilator+coverage+file+"$d/seed-$seed.dat" >"$d/seed-$seed.log" 2>&1 || rc=$?
 printf '%d\n' "$rc" >"$d/seed-$seed.exit"
 if [ "$rc" != 0 ]; then cat "$d/seed-$seed.log"; exit "$rc"; fi
done
grep -H CPU15_POLICY_CONSUMERS_PASS "$d"/seed-*.log

PYTHONDONTWRITEBYTECODE=1 python3 "$here/verify.py" "$root" "$d"
