#!/usr/bin/env bash
set -euo pipefail
if (($# != 2)); then echo "usage: $0 OPENSBI_V1_6_TAR_GZ OUTPUT_DIRECTORY" >&2; exit 2; fi
here=$(cd "$(dirname "$0")" && pwd)
source=$(realpath "$1")
out=$(realpath -m "$2")
cd "$here/../../../../.."
repo=$PWD
p="$repo/cores/cpu15/verification/linux/platform"
q="$p/epoch"
mkdir -p "$out"
if [[ -e "$out/hsm.log" ]];then echo "Use a fresh directory." >&2;exit 2;fi
printf '%s  %s\n' d11702103f177a2914e94eec57ce5ed820296d874f6b6525c4482e55d71a3667 "$source" | sha256sum --check --status
tar -xf "$source" -C "$out"
mkdir -p "$out/opensbi-1.6/platform/cpu15_lab_narrow"
cp -a "$p/opensbi-cpu15/." "$out/opensbi-1.6/platform/cpu15_lab_narrow/"
python3 - "$out/opensbi-1.6/platform/cpu15_lab_narrow/platform.c" "$p/cpu15-boot.dts" "$out/board-compact.dts" <<'PY'
from pathlib import Path
import sys
fw,normal,compact=map(Path,sys.argv[1:])
s=fw.read_text()
assert s.count('.size = 0x04000000,')==1
fw.write_text(s.replace('.size = 0x04000000,','/* Four context windows end at base + 0x204000. */\n\t.size = 0x00400000,'))
s=normal.read_text()
assert s.count('reg = <0 0x0c000000 0 0x04000000>;')==1
compact.write_text(s.replace('reg = <0 0x0c000000 0 0x04000000>;','reg = <0 0x0c000000 0 0x00400000>;'))
PY
cross=${CROSS_COMPILE:-riscv64-linux-gnu-}
"${cross}gcc" -march=rv64ima_zicsr_zifencei -mabi=lp64 -mno-relax -nostdlib -nostartfiles \
 -Wl,-Ttext=0x80200000,-e,_start,--build-id=none "$p/smp-hsm-smoke.S" -o "$out/hsm.elf"
"${cross}objcopy" -O binary -j .text "$out/hsm.elf" "$out/hsm.bin"
make -C "$out/opensbi-1.6" -j "${JOBS:-3}" O="$out/fw" PLATFORM=cpu15_lab_narrow FW_OPTIONS=0x1 CROSS_COMPILE="$cross" \
 FW_PAYLOAD_PATH="$out/hsm.bin" FW_FDT_PATH=
dtc -q -I dts -O dtb "$out/board-compact.dts" -o "$out/board.dtb"
python3 "$q/prepare.py" "$out"
python3 "$here/../generate.py" "$out/generated"
python3 - "$here" "$out" "$p" <<'PY'
import hashlib,json,sys
from pathlib import Path
here,out,p=map(Path,sys.argv[1:])
r=json.loads((here/'receipt.json').read_text())
paths=[]
for kind,name,sha in r['ordered_core_inputs']:
    f=(out/'generated' if kind=='candidate' else Path.cwd())/name
    assert hashlib.sha256(f.read_bytes()).hexdigest()==sha,name
    paths.append(str(f))
for kind,name,sha in r['board_inputs']:
    f=(out if kind=='generated' else Path.cwd())/name
    assert hashlib.sha256(f.read_bytes()).hexdigest()==sha,name
(out/'candidate.f').write_text('\n'.join(paths)+'\n')
PY
image="$out/fw/platform/cpu15_lab_narrow/firmware/fw_payload.bin"
# Reject any difference in the published input identity, rather than treating
# a different firmware build as reproduction of the archived witness.
python3 - "$here" "$image" "$out/board.dtb" <<'PY'
import hashlib,json,sys
from pathlib import Path
here,img,dtb=map(Path,sys.argv[1:])
e=json.loads((here/'receipt.json').read_text())['boot_sha256']
assert hashlib.sha256(img.read_bytes()).hexdigest()==e['firmware'],'firmware hash'
assert hashlib.sha256(dtb.read_bytes()).hexdigest()==e['dtb'],'device-tree hash'
PY
"${VERILATOR:-verilator}" --binary --timing --assert -Wall -Wno-PINMISSING -Wno-PINCONNECTEMPTY -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
 --output-split-cfuncs 500 --output-groups 16 --output-groups-size 8388608 -j "${JOBS:-3}" \
 --top-module cpu15_boot_epoch_soc_tb -GBOOT_TAGS=65536 --Mdir "$out/sim" -o default_board_compat -f "$out/candidate.f" \
 "$p"/cpu15_boot_{timer,timer_route,uart,plic,console_irq}.sv "$out"/cpu15_boot_epoch_{core,smp,soc}.sv "$q"/cpu15_boot_epoch_{barrier,soc_tb}.sv
"$out/sim/default_board_compat" +HSM_SMOKE +IMAGE="$image" +IMAGE_BYTES="$(stat -c %s "$image")" \
 +DTB="$out/board.dtb" +PROBE_EVERY=200000 +MAX_CYCLES=6500000 |tee "$out/hsm.log"
python3 "$q/validate-hsm.py" "$out/hsm.log"
