#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 1 ]];then echo "usage: $0 OUTPUT_DIRECTORY" >&2;exit 2;fi
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$1")
p=$(dirname "$here")
cd "$here/../../../../../.."
mkdir -p "$out"
python3 "$here/prepare.py" "$out"
cross=${CROSS_COMPILE:-riscv64-linux-gnu-}
v=${VERILATOR:-verilator}
"${cross}gcc" -march=rv64imac_zicsr -mabi=lp64 -mno-relax -nostdlib -nostartfiles \
  -Wl,-Ttext=0x80000000,-e,_start,--build-id=none "$here/copy.S" -o "$out/copy.elf"
"${cross}objcopy" -O binary -j .text "$out/copy.elf" "$out/copy.bin"
dtc -q -I dts -O dtb "$p/cpu15-boot.dts" -o "$out/boot.dtb"
"$v" --binary --timing --assert -Wall -Wno-PINMISSING -Wno-PINCONNECTEMPTY -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
  --output-split-cfuncs 500 --output-groups 16 --output-groups-size 8388608 -j "${JOBS:-5}" \
  --top-module cpu15_boot_epoch_soc_tb -GBOOT_TAGS=64 --Mdir "$out/sim" -o boot_epoch_soc -f "$p/sources.f" \
  "$p"/cpu15_boot_{timer,timer_route,uart,plic,console_irq}.sv "$out"/cpu15_boot_epoch_{core,smp,soc}.sv \
  "$here"/cpu15_boot_epoch_{barrier,soc_tb}.sv
sha256sum "$out/copy.bin" "$out/boot.dtb" "$out/sim/boot_epoch_soc"
"$out/sim/boot_epoch_soc" +COPY_PROBE +MAX_CYCLES=400000 +IMAGE="$out/copy.bin" \
  +IMAGE_BYTES="$(stat -c %s "$out/copy.bin")" +DTB="$out/boot.dtb" | tee "$out/run.log"
grep -q '^CHECKED CPU15_BOOT_RECYCLE ' "$out/run.log"
