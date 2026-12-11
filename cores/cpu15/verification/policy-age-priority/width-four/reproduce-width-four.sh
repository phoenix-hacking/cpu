#!/usr/bin/env bash
set -euo pipefail
if (($# != 1)); then
  echo "usage: $0 OUTPUT_DIRECTORY" >&2
  exit 2
fi
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$1")
cd "$here/../../../../.."
mkdir -p "$out"
"${VERILATOR:-verilator}" --binary --timing --assert --coverage-user \
  --output-split-cfuncs 500 --output-groups 16 --output-groups-size 8388608 \
  -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -Wno-PINMISSING \
  -j "${JOBS:-4}" -GWIDTH=4 --top-module cpu15_policy_age_priority_tb --Mdir "$out/sim" \
  -o cpu15_policy_age_priority -f "$here/../sources.f" >"$out/build.log" 2>&1
for seed in 1 42; do
  status=0
  (ulimit -c 0; timeout 60 "$out/sim/cpu15_policy_age_priority" +SEED="$seed" \
    +verilator+coverage+file+"$out/seed-$seed.dat") >"$out/seed-$seed.log" 2>&1 || status=$?
  printf '%d\n' "$status" >"$out/seed-$seed.exit"
done
python3 "$here/verify-width-four.py" "$out"
