#!/usr/bin/env bash
# Build the explicit minimal SMP OS-integration profile; external outputs stay outside git.
set -euo pipefail
if [[ $# != 4 || ! "$1" =~ ^2$ ]]; then
  echo "usage: $0 2 ARCHIVE_DIRECTORY SOURCE_DIRECTORY OUTPUT_DIRECTORY" >&2
  exit 2
fi
harts=$1
archives=$(realpath "$2")
sources=$(realpath "$3")
out=$(realpath -m "$4")
here=$(cd "$(dirname "$0")" && pwd)
guest="$here/guest$harts"
mkdir -p "$out" "$sources"
printf '%s  %s\n' a63096b2147411d683cecbf87622bb2ff4885bac2b3641d3d4f10250c89cdcf8 "$archives/linux-6.12.60.tar.xz" | sha256sum -c
printf '%s  %s\n' d11702103f177a2914e94eec57ce5ed820296d874f6b6525c4482e55d71a3667 "$archives/opensbi-v1.6.tar.gz" | sha256sum -c
[[ -d "$sources/linux-6.12.60" ]] || tar -xf "$archives/linux-6.12.60.tar.xz" -C "$sources"
[[ -d "$sources/opensbi-1.6" ]] || tar -xf "$archives/opensbi-v1.6.tar.gz" -C "$sources"
# The selected profile is a separate, reviewable Linux configuration. No kernel
# sources are patched and the same two-hart userspace program is retained.
python3 "$here/../../../tools/cpu05-07-backlog6-upstream.py" \
  --archives "$archives" --sources "$sources" --output "$out/upstream-source-audit.json"
cross=${CROSS_COMPILE:-riscv64-linux-gnu-}
jobs=${JOBS:-2}
"${cross}gcc" --version | head -1
"${cross}gcc" -march=rv64ima_zicsr_zifencei -mabi=lp64 -static -nostdlib -nostartfiles -mno-relax \
  -Wl,--build-id=none,-e,_start "$guest/init.S" -o "$out/init"
printf 'dir /dev 0755 0 0\nnod /dev/console 0600 0 0 c 5 1\nfile /init %s 0755 0 0\n' "$out/init" > "$out/initramfs.list"
sed "s|@INITRAMFS@|$out/initramfs.list|" "$guest/linux.fragment" > "$out/linux.fragment"
make -C "$sources/linux-6.12.60" O="$out/kernel" ARCH=riscv CROSS_COMPILE="$cross" \
  KCONFIG_ALLCONFIG="$out/linux.fragment" allnoconfig
python3 - "$out/kernel/.config" <<'PY'
from pathlib import Path
import sys
config = set(Path(sys.argv[1]).read_text().splitlines())
required = {
    'CONFIG_MMU=y', 'CONFIG_RISCV_SBI=y', 'CONFIG_SMP=y', 'CONFIG_NR_CPUS=2',
    'CONFIG_BINFMT_ELF=y', 'CONFIG_BLK_DEV_INITRD=y', 'CONFIG_EXPERT=y',
    'CONFIG_CRYPTO=y', 'CONFIG_CRYPTO_MANAGER_DISABLE_TESTS=y',
    '# CONFIG_SYSFS is not set', '# CONFIG_PROC_FS is not set',
    'CONFIG_HZ_100=y', 'CONFIG_HZ=100', 'CONFIG_CMDLINE_FORCE=y',
}
if not required <= config or not any(line.startswith('CONFIG_CMDLINE=') and 'mem=16M' in line for line in config):
    raise SystemExit('Generated kernel configuration does not match the minimal SMP contract: ' + repr(required - config))
print('PASS explicit minimal SMP kernel configuration')
PY
make -C "$sources/linux-6.12.60" O="$out/kernel" ARCH=riscv CROSS_COMPILE="$cross" -j "$jobs" Image
platform="cpu_backlog5_$harts"
mkdir -p "$sources/opensbi-1.6/platform/$platform/configs"
cp "$guest/platform.c" "$guest/objects.mk" "$guest/Kconfig" "$sources/opensbi-1.6/platform/$platform/"
cp "$guest/configs/defconfig" "$sources/opensbi-1.6/platform/$platform/configs/defconfig"
make -C "$sources/opensbi-1.6" O="$out/opensbi" -j "$jobs" PLATFORM="$platform" FW_OPTIONS=0x1 \
  CROSS_COMPILE="$cross" FW_PAYLOAD_PATH="$out/kernel/arch/riscv/boot/Image" FW_FDT_PATH=
dtc -q -I dts -O dtb "$guest/board.dts" -o "$out/board.dtb"
# Fresh guest entropy prevents the kernel waiting for an unmodelled entropy source.
# The seed-bearing DTB remains a private build input, not a repository artifact.
python3 - "$out/board.dtb" <<'PY'
import secrets,subprocess,sys
subprocess.run(['fdtput','-t','bx',sys.argv[1],'/chosen','rng-seed',
                *[f'{n:02x}' for n in secrets.token_bytes(32)]],check=True)
PY
sha256sum "$out/init" "$out/kernel/arch/riscv/boot/Image" "$out/kernel/.config" \
  "$out/opensbi/platform/$platform/firmware/fw_payload.bin" "$out/board.dtb" > "$out/inputs.sha256"
cat "$out/inputs.sha256"
