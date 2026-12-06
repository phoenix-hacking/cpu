#!/bin/sh
# Run one complete standalone regression and reject successful-but-vacuous exits.
set -eu
if [ "$#" -lt 3 ]; then
    echo 'Usage: run-fast.sh cpu01|cpu02 BINARY LOG [SIMULATOR_ARGUMENT ...]' >&2
    exit 2
fi
core=$1
binary=$2
log=$3
shift 3
case "$core" in
    cpu01|cpu02) ;;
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

# A simulator can call $finish before its checks and still return zero. Require
# exactly one complete summary for the selected core, with real comparisons and
# all 40 base operations. CPU2 additionally must have hit all 12 scenario IDs.
if ! awk -v core="$core" '
    BEGIN {
        summary = "^PASS " toupper(core) " tests=[1-9][0-9]* compared_events=[1-9][0-9]* base_operations=40/40 illegal_encodings=[1-9][0-9]* seed=[0-9]+ stalls=[01] max_delay=[0-9]+$"
    }
    /^PASS CPU[0-9]+ / {
        summaries++
        if ($0 ~ summary) valid_summaries++
    }
    /%Error:|%Fatal:/ { simulator_errors++ }
    /^COVER CPU02-V[0-9]+ / {
        scenario_lines[$2]++
        if (NF == 3 && $3 ~ /^[1-9][0-9]*$/) scenario_hits[$2]++
    }
    END {
        if (summaries != 1 || valid_summaries != 1 || simulator_errors != 0)
            exit 1
        if (core == "cpu02") {
            for (id = 1; id <= 12; id++) {
                name = sprintf("CPU02-V%03d", id)
                if (scenario_lines[name] != 1 || scenario_hits[name] != 1)
                    exit 1
            }
        }
    }
' "$log"; then
    cat "$log"
    echo "FAIL: $core lacks a complete, nonvacuous standalone regression summary or required scenario coverage" >&2
    exit 1
fi
python3 tools/evidence.py record-run --binary "$binary" --log "$log" \
    --runner tools/run-fast.sh --runner tools/run-fast-regress.sh --result pass \
    --command "$binary" "$@"
tail -12 "$log"
