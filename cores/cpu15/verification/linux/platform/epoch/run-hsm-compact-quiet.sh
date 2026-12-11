#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 2 ]]; then echo "usage: $0 OPENSBI_V1_6_TAR_GZ OUTPUT_DIRECTORY" >&2; exit 2; fi
here=$(cd "$(dirname "$0")" && pwd)
source=$(realpath "$1")
out=$(realpath -m "$2")
p=$(dirname "$here")
cd "$here/../../../../../.."
mkdir -p "$out"
printf '%s  %s\n' d11702103f177a2914e94eec57ce5ed820296d874f6b6525c4482e55d71a3667 "$source" | sha256sum -c
tar -xf "$source" -C "$out"
mkdir -p "$out/opensbi-1.6/platform/cpu15_lab_narrow"
cp -a "$p/opensbi-cpu15/." "$out/opensbi-1.6/platform/cpu15_lab_narrow/"
python3 - "$out/opensbi-1.6/platform/cpu15_lab_narrow/platform.c" "$p/cpu15-boot.dts" "$out/board-compact.dts" <<'PYMAP'
import sys
from pathlib import Path
fw, normal, compact = map(Path, sys.argv[1:])
s = fw.read_text()
old = '.size = 0x04000000,'
assert s.count(old) == 1
fw.write_text(s.replace(old, '/* Four context windows end at base + 0x204000. */\n\t.size = 0x00400000,'))
s = normal.read_text()
old = 'reg = <0 0x0c000000 0 0x04000000>;'
assert s.count(old) == 1
compact.write_text(s.replace(old, 'reg = <0 0x0c000000 0 0x00400000>;'))
PYMAP

cross=${CROSS_COMPILE:-riscv64-linux-gnu-}
"${cross}gcc" -march=rv64ima_zicsr_zifencei -mabi=lp64 -mno-relax -nostdlib -nostartfiles \
  -Wl,-Ttext=0x80200000,-e,_start,--build-id=none "$p/smp-hsm-smoke.S" -o "$out/hsm.elf"
"${cross}objcopy" -O binary -j .text "$out/hsm.elf" "$out/hsm.bin"
make -C "$out/opensbi-1.6" -j "${JOBS:-5}" O="$out/fw" PLATFORM=cpu15_lab_narrow FW_OPTIONS=0x1 CROSS_COMPILE="$cross" \
  FW_PAYLOAD_PATH="$out/hsm.bin" FW_FDT_PATH=
dtc -q -I dts -O dtb "$out/board-compact.dts" -o "$out/board.dtb"
python3 "$here/prepare.py" "$out"
"${VERILATOR:-verilator}" --binary --timing --assert -Wall \
  -Wno-PINMISSING -Wno-PINCONNECTEMPTY -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
  --output-split-cfuncs 500 --output-groups 16 --output-groups-size 8388608 -j "${JOBS:-5}" \
  --top-module cpu15_boot_epoch_soc_tb -GBOOT_TAGS=65536 --Mdir "$out/sim" -o boot_epoch_soc -f "$p/sources.f" \
  "$p"/cpu15_boot_{timer,timer_route,uart,plic,console_irq}.sv "$out"/cpu15_boot_epoch_{core,smp,soc}.sv \
  "$here"/cpu15_boot_epoch_{barrier,soc_tb}.sv
image="$out/fw/platform/cpu15_lab_narrow/firmware/fw_payload.bin"
sha256sum "$image" "$out/hsm.bin" "$out/board.dtb" "$out/sim/boot_epoch_soc"
"$out/sim/boot_epoch_soc" +HSM_SMOKE +IMAGE="$image" +IMAGE_BYTES="$(stat -c %s "$image")" \
  +DTB="$out/board.dtb" +PROBE_EVERY=200000 +MAX_CYCLES="${MAX_CYCLES:-6500000}" | tee "$out/hsm.log"
python3 "$here/validate-hsm.py" "$out/hsm.log"
