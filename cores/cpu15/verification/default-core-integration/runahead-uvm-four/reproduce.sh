#!/usr/bin/env bash
# Run from the root of the pinned release-candidate checkout.
set -euo pipefail
e=$1
out=$(realpath -m "$2")
uvm=$(realpath "${UVM_ROOT:?Set UVM_ROOT to the Accellera UVM source root}")
mkdir -p "$out"
python3 - "$e" <<'PY'
import hashlib,json,sys
from pathlib import Path
e=Path(sys.argv[1])
m=json.loads((e/'receipt.json').read_text())
for i in m['ordered_sources']:
    assert hashlib.sha256(Path(i['path']).read_bytes()).hexdigest()==i['sha256'],i
PY
"${VERILATOR:-verilator}" --cc --exe --main --timing --assert --coverage-user --output-split-cfuncs 500 --unroll-count 4 \
 --output-groups 32 --output-groups-size 8388608 -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD \
 +define+UVM_NO_DPI "+incdir+$uvm/src" "$uvm/src/uvm_pkg.sv" \
 -f "$e/sources.f" --top-module cpu15_ra_observer_top --Mdir "$out/sim" -o cpu15_ra_observer >"$out/build.log" 2>&1
make -C "$out/sim" -f Vcpu15_ra_observer_top.mk -j "${JOBS:-2}" OPT_FAST=-O0 OPT_SLOW=-O0 \
 "CXXFLAGS=--param=ggc-min-expand=5 --param=ggc-min-heapsize=16384" >>"$out/build.log" 2>&1
for seed in 1 42; do
  rc=0
  timeout "${SEED_TIMEOUT:-120}" "$out/sim/cpu15_ra_observer" +SEED="$seed" +verilator+coverage+file+"$out/seed-$seed.dat" >"$out/seed-$seed.log" 2>&1 || rc=$?
  printf '%d\n' "$rc" >"$out/seed-$seed.exit"
done
python3 "$e/verify.py" "$out"
