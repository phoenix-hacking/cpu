#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../cores/cpu$1"
opts=()
case "$1" in 15) ;; 16) opts+=(-DCPU16);; *) exit 2;; esac
case "$2" in boot) ;; limit) opts+=(-DSMALL_LIMIT);; *) exit 2;; esac
dest=obj_dir/graduation-$2-$3
mkdir -p "$dest"
verilator --binary --timing --assert -j "${JOBS:-3}" -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' \
  --unroll-count 4 -GWIDTH="$3" -Wno-PINMISSING --output-split-cfuncs 500 \
  --output-groups 64 --output-groups-size 4194304 "${opts[@]}" -f rtl/release.f \
  ../../verification/cpu15-16-completion/graduation_tb.sv --top-module graduation_tb --Mdir "$dest" -o sim
