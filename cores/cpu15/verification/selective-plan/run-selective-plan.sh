#!/usr/bin/env bash
set -euo pipefail
if (($#!=1));then echo "usage: $0 OUTPUT_DIR" >&2;exit 2;fi
here=$(cd "$(dirname "$0")" && pwd)
out=$(realpath -m "$1");mkdir -p "$out"
base=cpu15_selective_replay_plan
v=${VERILATOR:-verilator}
for test in positive truncated no_quiescence;do
  mkdir -p "$out/$test"
  src="$here/$base.sv"
  if [[ "$test" != positive ]];then
    patched="$out/$test/$base.sv"
    if [[ "$test" == truncated ]];then
      sed "s/replay_mask_o=selective_o?scan\[N\]/replay_mask_o=selective_o?scan[1]/" "$src" >"$patched"
    else
      sed 's/\&\&quiescent_i\&\&!competing_redirect_i/\&\&!competing_redirect_i/' "$src" >"$patched"
      # Keep the interface observable for this intentional gate bypass.
      sed -i 's/\&\&!competing_redirect_i\&\&root_token_i/\&\&(quiescent_i||!quiescent_i)\&\&!competing_redirect_i\&\&root_token_i/' "$patched"
    fi
    if cmp -s "$src" "$patched";then echo "mutation did not apply" >&2;exit 1;fi
    src="$patched"
  fi
  "$v" --binary --timing --assert -Wall --output-split-cfuncs 500 --output-groups 8 -j "${JOBS:-2}" \
    --top-module "${base}_tb" --Mdir "$out/$test/sim" -o "$base" \
    "$src" "$here/${base}_tb.sv" >"$out/$test/build.log" 2>&1
  rc=0
  (ulimit -c 0; "$out/$test/sim/$base") >"$out/$test/run.log" 2>&1 || rc=$?
  printf '%s\n' "$rc" >"$out/$test/exit"
  case "$test" in
    positive) test "$rc" -eq 0; grep -q '^CHECKED_CPU15_SELECTIVE_PLAN_MAX_DEPTH entries=16$' "$out/$test/run.log";
      grep -q '^CHECKED_CPU15_SELECTIVE_PLAN accepted=512 rejected=4608 edges=6727 transitive_edges=3415 retained=1218$' "$out/$test/run.log";;
    truncated) test "$rc" -ne 0; grep -q 'CPU15_SELECTIVE_GRAPH' "$out/$test/run.log";;
    no_quiescence) test "$rc" -ne 0; grep -q 'CPU15_SELECTIVE_FAIL_CLOSED class=0' "$out/$test/run.log";;
  esac
done
echo "CHECKED_CPU15_SELECTIVE_PLAN_SUITE positive_and_two_exact_negatives=1"
