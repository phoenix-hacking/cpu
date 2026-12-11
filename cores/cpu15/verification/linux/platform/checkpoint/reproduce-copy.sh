#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 1 ]];then echo "usage: $0 OUTPUT_DIRECTORY" >&2;exit 2;fi
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$1")
board=$(dirname "$here")
epoch="$board/epoch"
cd "$here/../../../../../.."
mkdir -p "$out"
python3 "$epoch/prepare.py" "$out"
cross=${CROSS_COMPILE:-riscv64-linux-gnu-}
"${cross}gcc" -march=rv64imac_zicsr -mabi=lp64 -mno-relax -nostdlib -nostartfiles \
  -Wl,-Ttext=0x80000000,-e,_start,--build-id=none "$epoch/copy.S" -o "$out/copy.elf"
"${cross}objcopy" -O binary -j .text "$out/copy.elf" "$out/copy.bin"
dtc -q -I dts -O dtb "$board/cpu15-boot.dts" -o "$out/board.dtb"
"${VERILATOR:-verilator}" --cc --exe --build --savable --assert -Wall \
   -Wno-PINMISSING -Wno-PINCONNECTEMPTY -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
   --output-split-cfuncs 500 --output-groups 16 --output-groups-size 8388608 -j "${JOBS:-5}" \
   --top-module cpu15_boot_linux_smp_tb --Mdir "$out/sim" -o boot_smp_checkpoint -f "$board/sources.f" \
   "$board"/cpu15_boot_{timer,timer_route,uart,plic,console_irq}.sv "$out"/cpu15_boot_epoch_{core,smp,soc}.sv \
   "$epoch/cpu15_boot_epoch_barrier.sv" "$here/cpu15_boot_linux_smp_tb.sv" "$here/driver.cpp"
o="$out/sim/boot_smp_checkpoint"
i="$out/copy.bin"
dt="$out/board.dtb"
h=$(sha256sum "$o" "$i" "$dt"|awk '{print $1}'|sha256sum|awk '{print $1}')
a=(+COPY_PROBE +INPUT_SHA256="$h" +MAX_CYCLES=400000 +IMAGE="$i" +IMAGE_BYTES="$(stat -c %s "$i")" +DTB="$dt")
"$o" "${a[@]}" +CHECKPOINT="$out/uninterrupted-unused" +SEGMENT_CYCLES=400000 >"$out/continuous.log"
rc=0
"$o" "${a[@]}" +CHECKPOINT="$out/copy-state" +SEGMENT_CYCLES=100000 >"$out/segment-1.log" || rc=$?
test "$rc" -eq 75
test -s "$out/copy-state"
"$o" "${a[@]}" +CHECKPOINT="$out/copy-state" +SEGMENT_CYCLES=300000 +RESUME >"$out/segment-2.log"
grep -q '^CPU15_RESTORED cycles=100000$' "$out/segment-2.log"
cmp <(grep '^CHECKED CPU15_CHECKPOINT_COPY ' "$out/continuous.log") <(grep '^CHECKED CPU15_CHECKPOINT_COPY ' "$out/segment-2.log")
grep '^CHECKED CPU15_CHECKPOINT_COPY ' "$out/segment-2.log"
