#!/usr/bin/env bash
set -euo pipefail
# Run from repository root. Build trees and downloaded sources are kept outside git.
if [[ $# != 3 || ! "$1" =~ ^(sbi|linux|linux-entropy)$ ]]; then
  echo "usage: $0 {sbi|linux|linux-entropy} SOURCE_ARCHIVE_DIRECTORY OUTPUT_DIRECTORY" >&2
  exit 2
fi
mode=$1
dist=$(realpath "$2")
build=$(realpath -m "$3")
here=$(cd "$(dirname "$0")" && pwd)
root=$(pwd)
mkdir -p "$build"
cd "$dist"
sha256sum -c <<'HASHES'
d11702103f177a2914e94eec57ce5ed820296d874f6b6525c4482e55d71a3667  opensbi-v1.6.tar.gz
HASHES
if [[ "$mode" != sbi ]]; then
  sha256sum -c <<'HASHES'
a63096b2147411d683cecbf87622bb2ff4885bac2b3641d3d4f10250c89cdcf8  linux-6.12.60.tar.xz
HASHES
  [[ -d "$build/linux-6.12.60" ]] || tar -xf linux-6.12.60.tar.xz -C "$build"
fi
[[ -d "$build/opensbi-1.6" ]] || tar -xf opensbi-v1.6.tar.gz -C "$build"
cd "$root"
dtb=cores/cpu05/firmware/cpu05.dtb
printf '%s  %s\n' '6cdec67b5f284344419248bb485f995d63d4ed2d9ad582cbd2043439eb68e619' "$dtb" | sha256sum -c
fragment="$here/linux.fragment"
if [[ "$mode" == linux-entropy ]]; then
  fragment="$here/linux-entropy.fragment"
  cp "$dtb" "$build/boot-entropy.dtb"
  dtb="$build/boot-entropy.dtb"
  # Give each simulation fresh entropy; never copy this DTB into evidence.
  python3 - "$dtb" <<'PYSEED'
import secrets
import subprocess
import sys
subprocess.run(['fdtput', '-t', 'bx', sys.argv[1], '/chosen', 'rng-seed',
                *[f'{n:02x}' for n in secrets.token_bytes(32)]], check=True)
PYSEED
fi
cross=${CROSS_COMPILE:-riscv64-linux-gnu-}
jobs=${JOBS:-3}
v=${VERILATOR:-verilator}
"${cross}gcc" --version | head -1
"$v" --version
if [[ "$mode" == sbi ]]; then
  cp "$here/opensbi-smoke.defconfig" "$build/opensbi-1.6/platform/generic/configs/cpu05_reference_defconfig"
  sbi_args=(PLATFORM_DEFCONFIG=cpu05_reference_defconfig)
  "${cross}gcc" -march=rv64imac_zicsr_zifencei -mabi=lp64 -mno-relax -nostdlib -nostartfiles \
    -Wl,-Ttext=0x80200000,-e,_start,--build-id=none "$here/sbi-smoke.S" -o "$build/sbi-smoke.elf"
  "${cross}objcopy" -O binary -j .text "$build/sbi-smoke.elf" "$build/sbi-smoke.bin"
  payload="$build/sbi-smoke.bin"
  run_args=(+SBI_SMOKE)
else
  "${cross}gcc" -march=rv64imac -mabi=lp64 -static -nostdlib -nostartfiles \
    -Wl,--build-id=none,-e,_start "$here/init.S" -o "$build/init"
  printf '%s\n' 'dir /dev 0755 0 0' 'nod /dev/console 0600 0 0 c 5 1' \
    "file /init $build/init 0755 0 0" > "$build/initramfs.list"
  sed "s|@INITRAMFS@|$build/initramfs.list|" "$fragment" > "$build/linux.fragment"
  make -C "$build/linux-6.12.60" ARCH=riscv CROSS_COMPILE="$cross" O="$build/kernel" \
    KCONFIG_ALLCONFIG="$build/linux.fragment" allnoconfig
  make -C "$build/linux-6.12.60" ARCH=riscv CROSS_COMPILE="$cross" O="$build/kernel" -j"$jobs" Image
  payload="$build/kernel/arch/riscv/boot/Image"
  run_args=()
  sbi_args=()
fi
make -C "$build/opensbi-1.6" -j"$jobs" O="$build/opensbi-$mode" PLATFORM=generic \
  CROSS_COMPILE="$cross" "${sbi_args[@]}" FW_PAYLOAD_PATH="$payload" FW_PAYLOAD_OFFSET=0x200000 FW_FDT_PATH=
guest="$build/opensbi-$mode/platform/generic/firmware/fw_payload.bin"
sha256sum "$payload" "$guest" "$dtb"
r=cores/cpu05/rtl
"$v" --binary --timing --assert -Wall -j "$jobs" --top-module cpu05_matched_boot_tb \
  --Mdir "$build/sim" -o cpu05_matched_boot_tb \
  "$r"/{cpu05_pkg,cpu05_fp_pkg,cpu05_fp_execute,rv64c_decode,rv64_execute,cpu05_pmp,cpu05_csr,cpu05_mmu,cpu05_engine,cpu05_core,cpu05_l2,cpu05_soc}.sv \
  "$here/cpu05_matched_boot_tb.sv"
stdbuf -oL "$build/sim/cpu05_matched_boot_tb" "${run_args[@]}" \
  +IMAGE="$guest" +IMAGE_BYTES="$(stat -c %s "$guest")" +DTB="$dtb" \
  +MAX_CYCLES="${MAX_CYCLES:-80000000}" | tee "$build/$mode.log"
if [[ "$mode" == sbi ]]; then
  grep -q '^CHECKED CPU05_SBI_SMOKE ' "$build/$mode.log"
else
  grep -q '^CHECKED CPU05_LINUX ' "$build/$mode.log"
fi
