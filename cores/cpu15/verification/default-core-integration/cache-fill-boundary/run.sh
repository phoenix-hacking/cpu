#!/usr/bin/env bash
set -euo pipefail
root=$(realpath "$1")
d=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$2")
v=$(command -v verilator)
mkdir -p "$out"
cd "$root"
c=cores/cpu15/rtl/runahead_integrated/cpu15_runahead_dcache.sv
pkg=(cores/cpu05/rtl/cpu05_pkg.sv cores/cpu08/rtl/cpu08_pkg.sv cores/cpu11/rtl/cpu11_pkg.sv)
build() {
 local width=$1 dir=$2 rtl=$3
 "$v" --binary --timing --assert -j 2 -Wall -Wno-PINCONNECTEMPTY -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PROCASSINIT -GPORTS="$width" \
   --top-module cpu15_cache_fill_boundary_tb --Mdir "$out/$dir" -o fill_tb \
   "${pkg[@]}" "$rtl" "$d/cpu15_cache_fill_boundary_tb.sv" >"$out/build-$dir.log" 2>&1
}
ulimit -c 0
for w in 1 2;do
 build "$w" "$w" "$c"
 "$out/$w/fill_tb" >"$out/run-$w.log" 2>&1 || { cat "$out/run-$w.log"; exit 1; }
 rm -f -- "$out/$w"/Vcpu15_cache_fill_boundary_tb__pch.h.*.gch
done
echo "Positive ports 1 and 2 passed."
python3 - "$c" "$out" <<'PY'
from pathlib import Path
import sys
source=Path(sys.argv[1]).read_text()
out=Path(sys.argv[2])
for name,old,new in (
 ('bank','prefetch_fill_version_i==version_d&&!refill_bank_o[fill_bank]&&','prefetch_fill_version_i==version_d&&'),
 ('write',"!(req_valid_i&&req_i.request.kind!=MEM_READ))begin","1'b1)begin"),
):
 if source.count(old)!=1: raise ValueError(f'unexpected mutation anchor {name}')
 path=out/f'mutant-{name}'
 path.mkdir(exist_ok=True)
 (path/'cpu15_runahead_dcache.sv').write_text(source.replace(old,new,1))
PY
for name in bank write; do
 build 1 "mut-$name" "$out/mutant-$name/cpu15_runahead_dcache.sv"
 rc=0
 "$out/mut-$name/fill_tb" >"$out/run-mut-$name.log" 2>&1 || rc=$?
 test "$rc" != 0
 case "$name" in bank) check=CPU15_CACHE_FILL_NORMAL_BANK_PRIORITY;; write) check=CPU15_CACHE_FILL_STORE_OVERLAP;; esac
 grep -q "%Fatal:.*$check ports=1" "$out/run-mut-$name.log"
 ! grep -q CPU15_CACHE_FILL_PASS "$out/run-mut-$name.log"
 rm -f -- "$out/mut-$name"/Vcpu15_cache_fill_boundary_tb__pch.h.*.gch
done
echo "Two deliberate missing-gate negative controls were rejected."
