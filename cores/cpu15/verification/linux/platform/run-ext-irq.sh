#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "${1:-build/cpu15-ext-irq}")
mkdir -p "$out"
cross=${CROSS_COMPILE:-riscv64-linux-gnu-}
rom() {
  "${cross}gcc" -march=rv64ima_zicsr_zifencei -mabi=lp64 -mno-relax -nostdlib -nostartfiles \
    -Wl,-Ttext=0x80000000,-e,_start,--build-id=none "$1" -o "$out/$2.elf"
  "${cross}objcopy" -O binary -j .text "$out/$2.elf" "$out/$2.bin"
}
rom "$here/ext-irq-smoke.S" smoke
sed 's/0x8000000000000009/0x8000000000000008/' "$here/ext-irq-smoke.S" >"$out/bad-cause.S"
rom "$out/bad-cause.S" bad-cause
dtc -I dts -O dtb "$here/cpu15-boot.dts" -o "$out/firmware.dtb"
"${VERILATOR:-verilator}" --binary --timing --assert -Wall \
  -Wno-PINMISSING -Wno-PINCONNECTEMPTY -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
  --output-split-cfuncs 500 --output-groups 16 --output-groups-size 8388608 -j "${JOBS:-3}" \
  --top-module cpu15_boot_ext_irq_tb --Mdir "$out/sim" -o cpu15_extirq -f "$here/sources.f" \
  "$here"/cpu15_boot_{timer,timer_route,uart,plic,console_irq,soc,ext_irq_tb}.sv
run() {
  "$out/sim/cpu15_extirq" +IMAGE="$out/$1.bin" +IMAGE_BYTES="$(stat -c %s "$out/$1.bin")" +DTB="$out/firmware.dtb"
}
run smoke | tee "$out/positive.log"
grep -q '^CHECKED CPU15_EXTERNAL_IRQ .*M0=1 S1=1$' "$out/positive.log"
if run bad-cause >"$out/negative.log" 2>&1; then
  echo 'Wrong-cause control unexpectedly passed.' >&2; exit 1
fi
grep -Fq 'bare-metal external IRQ payload reported failure' "$out/negative.log"
