#!/usr/bin/env bash
# Produce separate logs. Keep the prior checked record intact until every
# requested family succeeds, including the negative controls.
set -euo pipefail
out="${1:-obj_dir/logs}"
mkdir -p "$out"
run() {
  local file=$1
  shift
  echo "Running $file"
  "$@" >"$out/$file.log" 2>&1 || { tail -n 30 "$out/$file.log"; return 1; }
}
run checks make lint test images inherit
run proofs make formal
run mutations-final make rtl-mutation
run uvm-final make uvm ral-negative
run litmus-final make litmus
run reset make device
run scale-final make scale
run migrate-final make migrate
make obj_dir/v4/sim
if [[ -z "${GUEST_DIR:-}" ]]; then
  [[ -s obj_dir/guest/build/cpu22.hex ]] || make guest
  GUEST_DIR=obj_dir/guest/build
fi
run host0 python3 kernel/run.py "$GUEST_DIR" 0
run host7 python3 kernel/run.py "$GUEST_DIR" 7
run guest0 python3 kernel/run.py "$GUEST_DIR" 0 --vs
run linuxdma python3 kernel/run.py "$GUEST_DIR" 0 --vs --driver
run paired python3 kernel/run.py "$GUEST_DIR" 0 --paired
run hardware python3 ../../tools/rtl-hardware.py --cpu 23 --verilator "${VERILATOR:-verilator}"
run upstream make -C ../cpu22 report
python3 verification/report.py --compare "$out"
