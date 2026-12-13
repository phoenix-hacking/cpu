#!/usr/bin/env bash
# Run from cores/cpu16 with the guest output of build.sh.
set -euo pipefail
ulimit -c 0
obj=$(realpath "$1/build")
width=${2:?supply host width}
case "$width" in 4|6) ;; *) exit 2 ;; esac
folder="obj_dir/kernel-$width"
make -f verification/kernel/tests.mk build WIDTH="$width"
read -r -a symbols < "$obj/options"
if ! timeout 1500 "$folder/sim" +IMAGE="$obj/cpu16.hex" +LOG="$folder/events.raw" "${symbols[@]}" \
    > "$folder/boot.log" 2>&1; then
  tail -15 "$folder/boot.log"
  exit 1
fi
grep -E '^K9_(START_KERNEL|VECTOR|BOOT_PASS)' "$folder/boot.log"
