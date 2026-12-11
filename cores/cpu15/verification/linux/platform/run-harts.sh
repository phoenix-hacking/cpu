#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "${1:-build/cpu15-boot-harts}")
mkdir -p "$out"
cross=${CROSS_COMPILE:-riscv64-linux-gnu-}
rom() {
  "${cross}gcc" -march=rv64ima_zicsr_zifencei -mabi=lp64 -mno-relax -nostdlib -nostartfiles \
    -Wl,-Ttext=0x80000000,-e,_start,--build-id=none "$1" -o "$out/$2.elf"
  "${cross}objcopy" -O binary -j .text "$out/$2.elf" "$out/$2.bin"
}
rom "$here/boot_timer_harts.S" timer
sed 's/0x71a000/0x71a100/' "$here/boot_timer_harts.S" > "$out/bad_signature.S"
rom "$out/bad_signature.S" bad_signature
"${VERILATOR:-verilator}" --binary --timing --assert -Wall \
   -Wno-PINMISSING -Wno-PINCONNECTEMPTY -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
   --output-split-cfuncs 500 --output-groups 16 --output-groups-size 8388608 -j "${JOBS:-3}" \
   --top-module cpu15_boot_timer_harts_tb --Mdir "$out/sim" -o timer_harts -f "$here/sources.f" \
   "$here"/cpu15_boot_timer{,_route,_harts_tb}.sv
"$out/sim/timer_harts" +ROM="$out/timer.bin" | tee "$out/hart-interrupt.log"
grep -q '^CHECKED CPU15_BOOT_HARTS .*machine_timer_traps=1/1$' "$out/hart-interrupt.log"
if "$out/sim/timer_harts" +ROM="$out/bad_signature.bin" > "$out/hart-interrupt-negative.log" 2>&1; then
  echo 'Wrong-signature control unexpectedly passed.' >&2
  exit 1
fi
grep -F 'wrong or duplicate hart signature' "$out/hart-interrupt-negative.log"
