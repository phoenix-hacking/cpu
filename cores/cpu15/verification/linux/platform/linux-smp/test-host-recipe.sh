#!/usr/bin/env bash
# Test the host script without booting a second copy of the guest.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
m=$(mktemp -d)
trap 'rm -rf -- "$m"' EXIT
mkdir -p "$m/sim" "$m/fw/platform/cpu15_lab_narrow/firmware"
o="$m/sim/boot_smp_checkpoint"; i="$m/fw/platform/cpu15_lab_narrow/firmware/fw_payload.bin"; dt="$m/boot.dtb"
cat >"$o" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
for a in "$@"; do case "$a" in +CHECKPOINT=*) c=${a#*=};; esac; done
if [[ ! -e "$c" ]]; then
  echo dummy >"$c"
  printf 'CPU15_LINUX_SMP_SHARECPU15_CHECKPOINT cycles=3\n'
  exit 75
fi
printf 'CPU15_RESTORED cycles=3\nD_OKCHECKED CPU15_LINUX_SMP cycles=9 u_events=1000/1001 s_events=5/6 traps=2/2\n'
STUB
chmod 700 "$o"; printf dummy >"$i";printf dummy >"$dt"
sha256sum "$o" "$i" "$dt" >"$m/inputs.sha256"
rc=0
SEGMENTS=1 bash "$here/reproduce-linux-smp.sh" resume "$m" || rc=$?
test "$rc" -eq 75
SEGMENTS=1 bash "$here/reproduce-linux-smp.sh" resume "$m" | grep -q '^CPU15_LINUX_SMP_SHARED_OKCHECKED'
before=$(sha256sum "$m/linux.log")
SEGMENTS=1 bash "$here/reproduce-linux-smp.sh" resume "$m" | grep -q '^CPU15_LINUX_SMP_SHARED_OKCHECKED'
test "$before" = "$(sha256sum "$m/linux.log")"
printf altered >"$dt"
if SEGMENTS=1 bash "$here/reproduce-linux-smp.sh" resume "$m"; then
  echo "accepted mismatched input" >&2; exit 1
fi
echo "HOST_RECIPE_PASS segment_exit=75 split_marker=accepted completed_guest=not_rerun changed_input=rejected"
