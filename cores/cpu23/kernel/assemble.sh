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
riscv64-linux-gnu-as -march=rv64imach_zicsr --defsym PAIRED=1 -o "$t/paired.o" kernel/entry.S
guest=$(riscv64-linux-gnu-nm "$t/paired.o" | awk '$3=="guest" { print $1 }')
[ "$guest" = "00000000000000b0" ] || { echo "paired entry ABI changed" >&2; exit 1; }
riscv64-linux-gnu-ld -Ttext=0x80000000 -o "$t/paired" "$t/paired.o"
riscv64-linux-gnu-objcopy -O binary "$t/paired" "$t/paired.bin"
od -An -v -tx8 -w8 "$t/paired.bin" | sed 's/^ *//' > "$t/paired.hex"
if [ "${1:-}" = --write ]; then cp "$t/paired.hex" kernel/paired.hex; fi
cmp "$t/paired.hex" kernel/paired.hex
for file in driver host; do
riscv64-linux-gnu-as -march=rv64imach_zicsr -o "$t/driver.o" kernel/$file.S
riscv64-linux-gnu-ld -Ttext=0xe0588 -o "$t/driver" "$t/driver.o"
riscv64-linux-gnu-objcopy -O binary "$t/driver" "$t/driver.bin"
# Consume only the entry word and the driver text. The gap is Linux code.
python3 - "$t" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1])
data=(p/'driver.bin').read_bytes()
body=data[0x1c0000-0xe0588:]
assert 0<len(body)<4096 and len(body)%4==0
(p/'driver.hex').write_text(''.join(f"{int.from_bytes(d[i:i+4],'little'):08x}\n"
    for d in (data[:4],body) for i in range(0,len(d),4)))
PY
if [ "${1:-}" = --write ]; then cp "$t/driver.hex" kernel/$file.hex; fi
cmp "$t/driver.hex" kernel/$file.hex
done
