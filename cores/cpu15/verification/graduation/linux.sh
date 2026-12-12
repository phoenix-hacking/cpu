#!/bin/bash
# Build only the guest from the pinned SMP recipe, then use the current RTL.
set -euo pipefail
umask 077
g=$(cd "$(dirname "$0")" && pwd)
if [[ $# -ne 3 ]]; then
  echo "usage: bash linux.sh linux-6.12.60.tar.xz opensbi-v1.6.tar.gz OUTPUT" >&2
  exit 2
fi
dir=$(realpath -m "$3")
mkdir -p "$dir"
here="$g/../linux/platform/linux-smp"
python3 - "$here" "$dir/guest.sh" <<'PY'
from pathlib import Path
import shlex,sys
here=Path(sys.argv[1]).resolve()
s=(here/'reproduce-linux-smp.sh').read_text()
stop='  python3 "$epoch/prepare.py" "$out"'
root='here=$(cd "$(dirname "$0")" && pwd)'
if s.count(stop)!=1 or s.count(root)!=1:
    raise SystemExit('guest recipe changed')
Path(sys.argv[2]).write_text(s.split(stop)[0].replace(root,'here='+shlex.quote(str(here)))+'fi\n')
PY
bash "$dir/guest.sh" build "$1" "$2" "$dir/guest"
bash "$g/build-linux-model.sh" "$dir/board"
i="$dir/guest/fw/platform/cpu15_lab_narrow/firmware/fw_payload.bin"
"$dir/board/sim/kernel" +SV39_CHECKPOINT +MAX_CYCLES=8000000 \
   +IMAGE="$i" +IMAGE_BYTES="$(stat -c %s "$i")" +DTB="$dir/guest/boot.dtb" > "$dir/boot.log" 2>&1
python3 "$g/kernel.py" "$dir"
