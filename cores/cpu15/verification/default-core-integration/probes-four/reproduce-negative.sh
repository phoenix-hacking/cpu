#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
[[ $# == 2 ]] || { echo 'usage: reproduce-negative.sh EXACT_CANDIDATE HEALTHY_OUTPUT_DIR' >&2; exit 2; }
root="$(realpath -e "$1")"; d="$(realpath -e "$2")"
b="$d/wrap-order-negative"; mkdir -p "$b"
v="${VERILATOR:-verilator}"
exec 9>"$b/build.lock"; flock -n 9
test ! -e "$b/seed-1.exit" || { echo 'Existing negative result is preserved'; exit 5; }
python3 "$here/prepare-revocation.py" "$root" "$b"
top=cpu15_policy_probes_tb
cd "$root"
test "$(sha256sum "$b/cpu15_lsq.sv" | awk '{print $1}')" = fd7e0d460d68f75352aebdf198b569e52e4997df26c5ca1ef6f467d81d85dd71
"$v" --cc --exe --main --timing --assert --coverage-user --output-split-cfuncs 500 --unroll-count 4 --output-groups 32 --output-groups-size 8388608 -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -GWIDTH=4 -f "$b/sources.f" --top-module "$top" --Mdir "$b/sim" -o simulator >"$b/generate.log" 2>&1
make -C "$b/sim" -f V"$top".mk -j 2 OPT_FAST=-O0 OPT_SLOW=-O0 'CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384' >"$b/link.log" 2>&1
ulimit -c 0
rc=0
timeout 300 stdbuf -oL "$b/sim/simulator" +SEED=1 >"$b/seed-1.log" 2>&1 || rc=$?
printf '%d\n' "$rc" >"$b/seed-1.exit"
PYTHONDONTWRITEBYTECODE=1 python3 "$here/verify-negative.py" "$b" > "$b/verified.json"
cat "$b/verified.json"
