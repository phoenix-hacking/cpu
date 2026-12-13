#!/usr/bin/env bash
# Usage: bash kernel/build.sh linux-6.12.60.tar.xz EMPTY_WORK_DIRECTORY
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tarball=$(realpath "${1:?provide the Linux 6.12.60 source tarball}")
out=$(realpath -m "${2:?provide the guest build directory}")
src="$out/linux-6.12.60"
obj="$out/build"
if [[ -e "$src" || -e "$obj" ]]; then
  echo "Choose a new guest build directory for a clean build." >&2
  exit 2
fi
printf '%s  %s\n' a63096b2147411d683cecbf87622bb2ff4885bac2b3641d3d4f10250c89cdcf8 "$tarball" | sha256sum -c
mkdir -p "$obj"
tar -xf "$tarball" -C "$out"
export ARCH=riscv CROSS_COMPILE=${CROSS_COMPILE:-riscv64-linux-gnu-}
export KBUILD_BUILD_TIMESTAMP='2025-12-01 00:00:00 UTC' KBUILD_BUILD_HOST=cpu22
export KBUILD_BUILD_USER=cpu22 KBUILD_BUILD_VERSION=1
python3 "$here/install.py" "$src"
make -C "$src" O="$obj" tinyconfig
"$src/scripts/config" --file "$obj/.config" -e 64BIT -e MMU -e FPU -e RISCV_ISA_V \
  -e RISCV_ISA_C -d RISCV_ISA_V_PREEMPTIVE -e SMP -e RISCV_BOOT_SPINWAIT --set-val NR_CPUS 8 -e NUMA -d RANDOMIZE_BASE \
  -d RELOCATABLE -d BLK_DEV_INITRD -d STACKPROTECTOR -d KALLSYMS -e CMDLINE_FORCE \
  --set-str CMDLINE "no4lvl no5lvl" -d CMDLINE_FALLBACK -d CMDLINE_EXTEND -d DEBUG_KERNEL -d PRINTK
make -C "$src" O="$obj" olddefconfig
make -C "$src" O="$obj" -j"${JOBS:-2}" Image
python3 "$here/topology.py" 4 "$obj/cpu22.dts"
dtc -I dts -O dtb -o "$obj/cpu22.dtb" "$obj/cpu22.dts"
python3 "$here/image.py" "$obj"
"${CROSS_COMPILE}gcc" --version | head -1 > "$obj/compiler"
"${CROSS_COMPILE}ld" --version | head -1 > "$obj/linker"
dtc -v > "$obj/dtc"
