#!/bin/sh
set -eu
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
for image in entry device; do
riscv64-linux-gnu-as -march=rv64imach_zicsr -o "$t/entry.o" kernel/$image.S
riscv64-linux-gnu-ld -Ttext=0x80000000 -o "$t/entry" "$t/entry.o"
riscv64-linux-gnu-objcopy -O binary "$t/entry" "$t/entry.bin"
od -An -v -tx8 -w8 "$t/entry.bin" | sed 's/^ *//' > "$t/entry.hex"
if [ "${1:-}" = --write ]; then cp "$t/entry.hex" kernel/$image.hex; fi
cmp "$t/entry.hex" kernel/$image.hex
done
