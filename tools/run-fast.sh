#!/bin/sh
# Run one complete standalone regression and reject successful-but-vacuous exits.
set -eu
if [ "$#" -lt 3 ]; then
    echo 'Usage: run-fast.sh cpu01|cpu02|cpu03|cpu04 BINARY LOG [SIMULATOR_ARGUMENT ...]' >&2
    exit 2
fi
core=$1
binary=$2
log=$3
shift 3
case "$core" in
    cpu01|cpu02|cpu03|cpu04) ;;
    *) echo "No executable standalone regression for $core" >&2; exit 2 ;;
esac
mkdir -p "$(dirname "$log")"
python3 tools/evidence.py check-build --binary "$binary"
rm -f "$log.run.json"
if "$binary" "$@" >"$log" 2>&1; then
    :
else
    result=$?
    cat "$log"
    echo "FAIL: $core simulator exited with status $result" >&2
    exit "$result"
fi

# A zero exit can be an early $finish. Validate the complete selected suite,
# including independent requirement/family observations, before stamping it.
if ! python3 tools/suite_log.py "$core" fast "$log"; then
    cat "$log"
    echo "FAIL: $core lacks a complete, nonvacuous standalone regression" >&2
    exit 1
fi
python3 tools/evidence.py record-run --binary "$binary" --log "$log" \
    --runner tools/run-fast.sh --runner tools/run-fast-regress.sh --runner tools/suite_log.py --result pass \
    --command "$binary" "$@"
tail -12 "$log"
