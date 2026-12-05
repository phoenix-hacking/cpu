#!/bin/sh
# A successful simulator exit alone is insufficient: require completed checked
# programs and a clean UVM report. Expected failures require the intended oracle.
set -eu
test_name=${1:-cpu01_smoke_test}
seed=${2:-1}
binary=${3:-build/uvm/cpu01_uvm}
case "$test_name" in cpu01_smoke_test|cpu01_random_test|cpu01_fault_test|cpu01_reset_test|cpu01_latency_test|cpu01_mutation_test) ;;
  *) echo "Unknown executable test: $test_name" >&2; exit 2;; esac
case "$seed" in ''|*[!0-9]*) echo 'Seed must be an unsigned decimal integer' >&2; exit 2;; esac
mkdir -p build/results build/coverage
log="build/results/${test_name}-seed-${seed}.log"
coverage="build/coverage/${test_name}-seed-${seed}.dat"
rm -f "$coverage"
ulimit -c 0
if "$binary" "+UVM_TESTNAME=$test_name" +UVM_NO_RELNOTES "+verilator+seed+$seed" "+verilator+coverage+file+$coverage" >"$log" 2>&1; then
  result=0
else
  result=$?
fi
if [ "$test_name" = cpu01_mutation_test ]; then
  rm -f "$coverage"
  # UVM's default fatal action calls $finish; Verilator --binary may therefore
  # return zero even though the UVM report contains a fatal. Check the report.
  if { [ "$result" -ne 0 ] && [ "$result" -ne 134 ]; } ||
     ! grep -q 'UVM_FATAL.*\[CPU01_DIFF\]' "$log" ||
     ! grep -Eq '^UVM_FATAL[[:space:]]*:[[:space:]]*1$' "$log" ||
     ! grep -Eq '^UVM_ERROR[[:space:]]*:[[:space:]]*0$' "$log" ||
     grep -q '\[CPU01_CHECKED\].*completed_cases=' "$log"; then
    cat "$log"; echo 'FAIL: mutation was not rejected by the architectural scoreboard' >&2; exit 1
  fi
  echo "PASS: $test_name seed=$seed rejected by CPU01_DIFF (excluded from coverage)"
  exit 0
fi
if [ "$result" -ne 0 ]; then rm -f "$coverage"; cat "$log"; exit "$result"; fi
if grep '^UVM_WARNING.*\[' "$log" | grep -Ev '\[(NO_DPI_USED|NO_VISIT_CHECK)\]'; then
  rm -f "$coverage"
  echo 'FAIL: unexpected UVM warning (only documented no-DPI library notices are allowed)' >&2
  exit 1
fi
if ! grep -q '\[CPU01_CHECKED\].*completed_cases=[1-9]' "$log" ||
   ! grep -Eq '^UVM_ERROR[[:space:]]*:[[:space:]]*0$' "$log" ||
   ! grep -Eq '^UVM_FATAL[[:space:]]*:[[:space:]]*0$' "$log"; then
  rm -f "$coverage"
  cat "$log"; echo 'FAIL: incomplete or non-clean UVM report' >&2; exit 1
fi
if [ ! -s "$coverage" ]; then
  echo "FAIL: missing coverage database $coverage" >&2
  exit 1
fi
grep -E '\[CPU01_CHECKED\]|\[CPU01_COVERAGE\]' "$log"
echo "PASS: $test_name seed=$seed"
