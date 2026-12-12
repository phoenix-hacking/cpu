#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
dir=$(realpath -m "$1")
p=verification/linux/platform
g=verification/graduation
mkdir -p "$dir"
python3 "$g/board.py" "$dir"
verilator --cc --exe --build --assert -Wall --unroll-count 4 \
  -Wno-PINMISSING -Wno-PINCONNECTEMPTY -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
  --output-split-cfuncs 500 --output-groups 48 --output-groups-size 8388608 \
  -j "${JOBS:-4}" -MAKEFLAGS 'OPT_FAST=-O2 OPT_SLOW=-O0' \
  --top-module cpu15_kernel_tb --Mdir "$dir/sim" -o kernel -f rtl.f \
  rtl/cpu06_{pkg,l1,fabric}.sv "$p"/cpu15_boot_{timer,timer_route,uart,plic,console_irq}.sv \
  "$dir"/cpu15_boot_epoch_{core,smp,soc}.sv "$p"/epoch/cpu15_boot_epoch_barrier.sv \
  "$g/cpu15_kernel_tb.sv" "$PWD/$g/boot.cpp"
