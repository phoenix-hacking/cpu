#!/bin/sh
set -eu
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
for name in litmus migrate context scale; do
  "${CROSS_COMPILE:-riscv64-linux-gnu-}as" -march=rv64imafdv_zicsr -mabi=lp64 -o "$d/$name.o" tb/$name.S
  "${CROSS_COMPILE:-riscv64-linux-gnu-}ld" --no-relax -Ttext=0x80000000 -e 0x80000000 -o "$d/$name" "$d/$name.o"
  "${CROSS_COMPILE:-riscv64-linux-gnu-}objcopy" -j .text -O binary "$d/$name" "$d/$name.bin"
  od -An -v -tx8 --endian=little -w8 "$d/$name.bin" | sed 's/^ *//' > "$d/$name.hex"
  if [ "$name" = scale ]; then
    python3 - "$d/$name.bin" <<'PYTHON'
import re, sys
from pathlib import Path
words = re.findall(r"rom\[(\d+)\]=64'h([a-fA-F0-9_]+)", Path('tb/cpu24_system_tb.sv').read_text())
if [int(i) for i,_ in words] != list(range(6)):
    raise ValueError('unexpected scale ROM')
data = b''.join(int(word,16).to_bytes(8,'little') for _,word in words)
if Path(sys.argv[1]).read_bytes()+bytes(4) != data:
    raise ValueError('scale.S differs from the inline ROM')
PYTHON
    continue
  fi
  if [ "${1:-}" = generate ]; then cp "$d/$name.hex" tb/$name.hex; fi
  cmp tb/$name.hex "$d/$name.hex"
done
echo IMAGE_PASS
