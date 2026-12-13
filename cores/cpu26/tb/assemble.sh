#!/bin/sh
set -eu
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
for name in litmus scale; do
  "${CROSS_COMPILE:-riscv64-linux-gnu-}as" -march=rv64ima_zicsr -mabi=lp64 -o "$d/$name.o" tb/$name.S
  "${CROSS_COMPILE:-riscv64-linux-gnu-}ld" --no-relax -Ttext=0x80000000 -e 0x80000000 -o "$d/$name" "$d/$name.o"
  "${CROSS_COMPILE:-riscv64-linux-gnu-}objcopy" -j .text -O binary "$d/$name" "$d/$name.bin"
  od -An -v -tx8 --endian=little -w8 "$d/$name.bin" | sed 's/^ *//' > "$d/$name.hex"
  if [ "$name" = litmus ]; then
    if [ "${1:-}" = generate ]; then cp "$d/$name.hex" tb/litmus.hex; fi
    cmp tb/litmus.hex "$d/$name.hex"
  else
    python3 - "$d/scale.hex" <<'PY'
from pathlib import Path
import sys,re
s=Path('tb/cpu22_system_tb.sv').read_text()
words=[int(x.replace('_',''),16) for x in re.findall(r"rom\[\d\]=64'h([0-9a-f_]+)",s)]
if words!=[int(x,16) for x in Path(sys.argv[1]).read_text().splitlines()]:
    raise ValueError('scale program differs from ROM')
PY
  fi
done
echo IMAGE_PASS
