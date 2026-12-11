#!/usr/bin/env bash
# Build the same two-hart compatibility profile, then run/resume without publishing guest state.
set -euo pipefail
umask 077
here=$(cd "$(dirname "$0")" && pwd)
board=$(dirname "$here")
root=$(cd "$here/../../../../../.." && pwd)
epoch="$board/epoch"
checkpoint="$board/checkpoint"
mode=${1:-}
if [[ "$mode" == build && $# == 4 ]];then
  kernel_src=$(realpath "$2"); opensbi_src=$(realpath "$3"); out=$(realpath -m "$4")
elif [[ "$mode" == resume && $# == 2 ]];then
  out=$(realpath "$2")
else
  echo "usage: $0 build LINUX_6_12_60_TAR_XZ OPENSBI_V1_6_TAR_GZ OUTPUT | resume OUTPUT" >&2
  exit 2
fi
if [[ "$out" =~ [[:space:]] ]];then echo "Use an output directory without spaces." >&2;exit 2;fi
mkdir -p "$out"; cd "$root"
exec 9>"$out/run.lock"
flock -n 9 || { echo "This guest already has a live runner." >&2;exit 73; }
cross=${CROSS_COMPILE:-riscv64-linux-gnu-}
j=${JOBS:-4}
o="$out/sim/boot_smp_checkpoint"
i="$out/fw/platform/cpu15_lab_narrow/firmware/fw_payload.bin"
dt="$out/boot.dtb"
log="$out/linux.log"
state="$out/state"
receipt() {
  awk '
    { sub(/\r$/,"") }
    /^CPU15_RESTORED cycles=[0-9]+$/ { next }
    /CPU15_CHECKPOINT cycles=[0-9]+$/ { sub(/CPU15_CHECKPOINT cycles=[0-9]+$/,""); fragment=fragment $0; next }
    {
      line=fragment $0; fragment=""
      if (line ~ /^(CPU15_LINUX_SMP_SHARED_OK)?CHECKED CPU15_LINUX_SMP cycles=[0-9]+ u_events=[0-9]+\/[0-9]+ s_events=[0-9]+\/[0-9]+ traps=[0-9]+\/[0-9]+$/) {
        $0=line
        split($4,f,"="); split(f[2],u,"/")
        if(u[1]>=1000&&u[2]>=1000){print; found++}
      }
    }
    END {exit found==1?0:1}
  ' "$1"
}
if [[ "$mode" == build ]];then
  test ! -e "$state"; test ! -e "$out/inputs.sha256"
  printf '%s  %s\n' a63096b2147411d683cecbf87622bb2ff4885bac2b3641d3d4f10250c89cdcf8 "$kernel_src" | sha256sum -c
  printf '%s  %s\n' d11702103f177a2914e94eec57ce5ed820296d874f6b6525c4482e55d71a3667 "$opensbi_src" | sha256sum -c
  tar -xf "$kernel_src" -C "$out"
  tar -xf "$opensbi_src" -C "$out"
  mkdir -p "$out/linux-obj" "$out/opensbi-1.6/platform/cpu15_lab_narrow"
  "${cross}gcc" -march=rv64ima_zicsr_zifencei -mabi=lp64 -static -nostdlib -nostartfiles \
    -mno-relax -Wl,--build-id=none "$here/smp-init.S" -o "$out/init"
  printf 'dir /dev 0755 0 0\nnod /dev/console 0600 0 0 c 5 1\nfile /init %s 0755 0 0\n' "$out/init" >"$out/initramfs.list"
  python3 - "$here/linux-smp.full.config" "$out/linux-obj/.config" "$out/initramfs.list" <<'PYCFG'
import sys
from pathlib import Path
src,dst,listing=map(Path,sys.argv[1:])
text=src.read_text()
assert text.count('@CPU15_INITRAMFS_LIST@')==1
assert '"' not in str(listing) and '\\' not in str(listing)
dst.write_text(text.replace('@CPU15_INITRAMFS_LIST@',str(listing)))
PYCFG
  make -C "$out/linux-6.12.60" O="$out/linux-obj" ARCH=riscv CROSS_COMPILE="$cross" olddefconfig
  grep -qx 'CONFIG_SMP=y' "$out/linux-obj/.config"
  grep -qx 'CONFIG_NR_CPUS=2' "$out/linux-obj/.config"
  make -C "$out/linux-6.12.60" O="$out/linux-obj" ARCH=riscv CROSS_COMPILE="$cross" -j "$j" Image
  cp -a "$board/opensbi-cpu15/." "$out/opensbi-1.6/platform/cpu15_lab_narrow/"
  python3 - "$out/opensbi-1.6/platform/cpu15_lab_narrow/platform.c" "$board/cpu15-boot.dts" "$out/board-compact.dts" <<'PYMAP'
import sys
from pathlib import Path
fw,normal,compact=map(Path,sys.argv[1:])
a='.size = 0x04000000,'
s=fw.read_text()
assert s.count(a)==1
fw.write_text(s.replace(a,'/* Four context windows end at base + 0x204000. */\n\t.size = 0x00400000,'))
a='reg = <0 0x0c000000 0 0x04000000>;'
s=normal.read_text()
assert s.count(a)==1
compact.write_text(s.replace(a,'reg = <0 0x0c000000 0 0x00400000>;'))
PYMAP
  make -C "$out/opensbi-1.6" O="$out/fw" -j "$j" PLATFORM=cpu15_lab_narrow FW_OPTIONS=0x1 CROSS_COMPILE="$cross" \
    FW_PAYLOAD_PATH="$out/linux-obj/arch/riscv/boot/Image" FW_FDT_PATH=
  dtc -q -I dts -O dtb "$out/board-compact.dts" -o "$dt"
  python3 - "$dt" <<'PYSEED'
import secrets,subprocess,sys
subprocess.run(['fdtput','-t','bx',sys.argv[1],'/chosen','rng-seed',
                *[f'{x:02x}' for x in secrets.token_bytes(32)]],check=True)
PYSEED
  python3 "$epoch/prepare.py" "$out"
  "${VERILATOR:-verilator}" --cc --exe --build --savable --assert -Wall \
    -Wno-PINMISSING -Wno-PINCONNECTEMPTY -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
    --output-split-cfuncs 500 --output-groups 16 --output-groups-size 8388608 -j "$j" \
    --top-module cpu15_boot_linux_smp_tb --Mdir "$out/sim" -o boot_smp_checkpoint -f "$board/sources.f" \
    "$board"/cpu15_boot_{timer,timer_route,uart,plic,console_irq}.sv "$out"/cpu15_boot_epoch_{core,smp,soc}.sv \
    "$epoch/cpu15_boot_epoch_barrier.sv" "$checkpoint/cpu15_boot_linux_smp_tb.sv" "$checkpoint/driver.cpp"
  sha256sum "$o" "$i" "$dt" >"$out/inputs.pending"
  mv "$out/inputs.pending" "$out/inputs.sha256"
fi
sha256sum --check --status "$out/inputs.sha256"
if [[ -f "$log" ]] && receipt "$log";then exit 0;fi
if [[ -f "$log" ]] && grep -qE '^[^[:space:]]+.*%Fatal|^%Error:' "$log";then
  echo "Guest log already contains a terminal error; investigate before attempting another run." >&2;exit 1
fi
h=$(awk '{print $1}' "$out/inputs.sha256"|sha256sum|awk '{print $1}')
args=(+INPUT_SHA256="$h" +IMAGE="$i" +IMAGE_BYTES="$(stat -c %s "$i")" +DTB="$dt" +MAX_CYCLES=250000000)
for ((n=0;n<${SEGMENTS:-8};n++));do
  resume=(); if [[ -f "$state" ]];then resume=(+RESUME);fi
  rc=0
  timeout "${SEGMENT_TIMEOUT_SECONDS:-260}" stdbuf -oL "$o" "${args[@]}" "${resume[@]}" +CHECKPOINT="$state" \
    +SEGMENT_CYCLES="${SEGMENT_CYCLES:-250000}" >>"$log" 2>&1 || rc=$?
  if ((rc==0));then receipt "$log";exit $?;fi
  if ((rc!=75));then exit "$rc";fi
done
exit 75
