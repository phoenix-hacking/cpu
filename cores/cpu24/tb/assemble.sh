#!/bin/sh
set -eu
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
for name in litmus migrate context; do
  "${CROSS_COMPILE:-riscv64-linux-gnu-}as" -march=rv64imafdv_zicsr -mabi=lp64 -o "$d/$name.o" tb/$name.S
  "${CROSS_COMPILE:-riscv64-linux-gnu-}ld" --no-relax -Ttext=0x80000000 -e 0x80000000 -o "$d/$name" "$d/$name.o"
  "${CROSS_COMPILE:-riscv64-linux-gnu-}objcopy" -j .text -O binary "$d/$name" "$d/$name.bin"
  od -An -v -tx8 --endian=little -w8 "$d/$name.bin" | sed 's/^ *//' > "$d/$name.hex"
  if [ "${1:-}" = generate ]; then cp "$d/$name.hex" tb/$name.hex; fi
  cmp tb/$name.hex "$d/$name.hex"
done
echo IMAGE_PASS
