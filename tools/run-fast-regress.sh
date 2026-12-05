#!/bin/sh
set -eu
mkdir -p build/results
run_case() {
    label=$1
    shift
    log="build/results/fast-$label.log"
    if ! build/fast/cpu01_tb "$@" >"$log" 2>&1; then
        cat "$log"
        exit 1
    fi
    tail -8 "$log"
}
run_case seed-1 +SEED=1
run_case seed-42 +SEED=42
run_case no-stalls +SEED=1 +NO_STALLS
run_case long-delay +SEED=20261205 +MAX_DELAY=31
