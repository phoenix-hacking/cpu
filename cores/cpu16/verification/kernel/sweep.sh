#!/usr/bin/env bash
# Build sequentially to bound compiler memory. Once built, simulations
# share only read-only inputs and can run in parallel.
set -euo pipefail
ulimit -c 0
here=verification/kernel
tarball=${1:?set LINUX_TAR to the absolute path to linux-6.12.60.tar.xz}
mkdir -p obj_dir
guest=$(mktemp -d "$PWD/obj_dir/guest.XXXXXXXX")
trap 'rm -rf -- "$guest"' EXIT
bash "$here/build.sh" "$tarball" "$guest"
make -f "$here/tests.mk" checker
for width in 4 6; do
  make -f "$here/tests.mk" build WIDTH="$width"
done
pids=()
for width in 4 6; do
  bash "$here/boot.sh" "$guest" "$width" &
  pids+=("$!")
done
for mutation in increment save-source; do
  python3 "$here/mutants.py" "$guest" "$mutation" &
  pids+=("$!")
done
failed=0
for pid in "${pids[@]}"; do
  wait "$pid" || failed=1
done
if ((failed)); then exit 1; fi
python3 "$here/run.py" record --guest "$guest" --verilator "${VERILATOR:-verilator}"
