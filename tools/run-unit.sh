#!/bin/sh
# Unit and SoC suites have independent non-vacuity summaries and build stamps.
set -eu
if [ "$#" -lt 4 ]; then
  echo 'Usage: run-unit.sh cpu03|cpu04 unit|soc BINARY LOG [SIMULATOR_ARGUMENT ...]' >&2
  exit 2
fi
core=$1
tier=$2
binary=$3
log=$4
shift 4
case "$core:$tier" in cpu03:unit|cpu04:unit|cpu04:soc) ;; *) echo 'Unsupported unit/SoC suite' >&2; exit 2;; esac
# SoC build provenance includes the repository's protected_demo firmware. A
# replacement image needs its own declared provenance contract and is not a
# supported override of this regression target.
if [ "$tier" = soc ]; then
  for argument in "$@"; do
    case "$argument" in
      +FIRMWARE=*) echo 'FAIL: this SoC regression only accepts its provenance-bound protected_demo firmware' >&2; exit 2;;
    esac
  done
fi
mkdir -p "$(dirname "$log")"
python3 tools/evidence.py check-build --binary "$binary"
rm -f "$log.run.json"
if "$binary" "$@" >"$log" 2>&1; then :; else result=$?; cat "$log"; exit "$result"; fi
if ! python3 tools/suite_log.py "$core" "$tier" "$log"; then
  cat "$log"
  exit 1
fi
python3 tools/evidence.py record-run --binary "$binary" --log "$log" \
  --runner tools/run-unit.sh --runner tools/suite_log.py --result pass --command "$binary" "$@"
tail -16 "$log"
