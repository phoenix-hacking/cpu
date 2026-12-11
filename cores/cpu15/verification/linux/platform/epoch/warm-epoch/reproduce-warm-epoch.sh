#!/usr/bin/env bash
set -euo pipefail
if (($# != 1)); then echo "usage: $0 OUTPUT_DIRECTORY" >&2; exit 2; fi
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$1")
p=$(dirname "$(dirname "$here")")
epoch=$(dirname "$here")
cd "$here/../../../../../../.."
mkdir -p "$out"
python3 "$epoch/prepare.py" "$out"
python3 "$here/generate.py" "$out" "$out"
cross=${CROSS_COMPILE:-riscv64-linux-gnu-}
v=${VERILATOR:-verilator}
for case in good bad; do
  extra=()
  if [[ "$case" == bad ]]; then extra=(-DBAD_SIGNATURE); fi
  "${cross}gcc" -march=rv64imac_zicsr -mabi=lp64 -mno-relax -nostdlib -nostartfiles -static -no-pie \
    "${extra[@]}" -Wl,-Ttext=0x80000000,-e,_start,--build-id=none \
    "$here/handshake.S" -o "$out/$case.elf"
  "${cross}objcopy" -O binary -j .text "$out/$case.elf" "$out/$case.bin"
done
dtc -q -I dts -O dtb "$p/cpu15-boot.dts" -o "$out/boot.dtb"
"$v" --binary --timing --assert -Wall -Wno-PINMISSING -Wno-PINCONNECTEMPTY -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
  --output-split-cfuncs 500 --output-groups 16 --output-groups-size 8388608 -j "${JOBS:-3}" \
  --top-module cpu15_warm_epoch_tb --Mdir "$out/sim" -o cpu15_warm_epoch -f "$p/sources.f" \
  "$p"/cpu15_boot_{timer,timer_route,uart,plic,console_irq}.sv "$out"/cpu15_warm_epoch_{core,smp,soc}.sv \
  "$epoch/cpu15_boot_epoch_barrier.sv" "$here/cpu15_warm_epoch_tb.sv" >"$out/build.log" 2>&1
for case in good bad; do
  rc=0
  (ulimit -c 0; timeout 65 "$out/sim/cpu15_warm_epoch" +COPY_PROBE +MAX_CYCLES=350000 \
    +IMAGE="$out/$case.bin" +IMAGE_BYTES="$(stat -c %s "$out/$case.bin")" +DTB="$out/boot.dtb") \
    >"$out/$case.log" 2>&1 || rc=$?
  printf '%s\n' "$rc" >"$out/$case.exit"
done
python3 "$here/verify-warm-epoch.py" "$out"
