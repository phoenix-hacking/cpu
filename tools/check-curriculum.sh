#!/bin/sh
set -eu
project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$project_dir"
python3 tools/check-curriculum.py
n=1
while [ "$n" -le 28 ]; do
  cpu=$(printf 'cpu%02d' "$n")
  for file in "cores/$cpu/README.md" "cores/$cpu/verification.md"; do
    if [ ! -s "$file" ]; then echo "Missing curriculum deliverable: $file" >&2; exit 1; fi
  done
  prefix=$(printf 'CPU%02d-V' "$n")
  if ! grep -q "$prefix" "cores/$cpu/verification.md"; then
    echo "Missing stage-specific verification requirements: $cpu" >&2; exit 1
  fi
  n=$((n+1))
done
if grep -R -n 'cite\|filecite\|TODO.*source\|FIXME' README.md curriculum docs cores; then
  echo 'Unresolved source tokens or editing markers in curriculum' >&2; exit 1
fi
echo 'PASS: all 28 lessons and verification plans are present, with stable requirement IDs.'
