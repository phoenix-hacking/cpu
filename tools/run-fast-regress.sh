#!/bin/sh
set -eu
binary=${1:-build/fast/cpu01_tb}
logdir=${2:-build/results}
core=${3:-}
if [ -z "$core" ]; then
    case "$(basename "$binary")" in
        cpu01_tb) core=cpu01 ;;
        cpu02_tb) core=cpu02 ;;
        cpu03_tb) core=cpu03 ;;
        cpu04_tb) core=cpu04 ;;
        *) echo 'Provide cpu01 through cpu04 as the third argument for a custom binary name.' >&2; exit 2 ;;
    esac
fi
script_dir=$(CDPATH= cd "$(dirname "$0")" && pwd)
mkdir -p "$logdir"
run_case() {
    label=$1
    shift
    log="$logdir/fast-$label.log"
    sh "$script_dir/run-fast.sh" "$core" "$binary" "$log" "$@"
}
run_case seed-1 +SEED=1
run_case seed-42 +SEED=42
run_case no-stalls +SEED=1 +NO_STALLS
run_case long-delay +SEED=20261205 +MAX_DELAY=31
