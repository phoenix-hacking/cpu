#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
[[ $# == 2 ]] || { echo 'usage: reproduce.sh EXACT_CANDIDATE FRESH_OUTPUT' >&2; exit 2; }
root="$(realpath -e "$1")"; mkdir -p "$2"; d="$(realpath -e "$2")"
[[ -z "$(ls -A "$d")" ]]
a="$here/.."; v="${VERILATOR:-verilator}"
base="$d/previous"; nom="$d/nominal"
python3 "$a/cache-pollution/prepare.py" "$root" "$base"
python3 "$a/cache-bank-collision/prepare-collision.py" "$base" "$nom"
exec 9>"$d/build.lock"; flock -n 9
test ! -e "$d/seed-1.exit"
python3 "$here/prepare.py" "$root" "$nom" "$d"
cd "$root"
top=cpu15_cache_bank_collision_tb
"$v" --cc --exe --main --timing --assert --coverage-user --output-split-cfuncs 500 --unroll-count 4 --output-groups 16 --output-groups-size 8388608 -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -GWIDTH=6 -f "$d/sources.f" --top-module "$top" --Mdir "$d/sim" -o cpu15_cache_bank_collision >"$d/generate.log" 2>&1
make -C "$d/sim" -f V"$top".mk -j 2 OPT_FAST=-O0 OPT_SLOW=-O0 'CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384' >"$d/link.log" 2>&1
ulimit -c 0
rc=0
timeout 300 stdbuf -oL "$d/sim/cpu15_cache_bank_collision" +SEED=1 +TRACE_FILE="$d/seed-1.trace" >"$d/seed-1.log" 2>&1 || rc=$?
printf '%d\n' "$rc" >"$d/seed-1.exit"
PYTHONDONTWRITEBYTECODE=1 python3 "$here/verify.py" "$d"
