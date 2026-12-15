#!/usr/bin/env bash
# Reuse V009's guest, monitor and independent checker at the release boundary.
set -euo pipefail
cd "$(dirname "$0")/../../cores/cpu16"
w=${1:?width}
out=obj_dir/graduation-vector-$w
mkdir -p "$out"
case "$2" in
build)
  sed -e 's/cpu16_ooo #/cpu16_guarded_core #/' -e 's/dut\.service/dut.core.service/g' \
    tb/cpu16_kernel_tb.sv > "$out/cpu16_kernel_tb.sv"
  verilator --binary --timing --assert -j "${JOBS:-3}" -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' \
    --unroll-count 4 -GWIDTH="$w" -Wno-PINMISSING --output-split-cfuncs 500 \
    --output-groups 64 --output-groups-size 4194304 -f rtl/release.f "$out/cpu16_kernel_tb.sv" \
    --top-module cpu16_kernel_tb --Mdir "$out" -o sim ;;
run)
  obj=${3:?absolute guest build directory}
  read -r -a symbols < "$obj/options"
  timeout 1500 "$out/sim" +IMAGE="$obj/cpu16.hex" +LOG="$out/events.raw" "${symbols[@]}" > "$out/boot.log"
  grep '^K9_BOOT_PASS ' "$out/boot.log" ;;
*) exit 2 ;;
esac
