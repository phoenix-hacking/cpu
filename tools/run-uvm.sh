#!/bin/sh
# A successful simulator exit alone is insufficient: require completed checked
# programs and a clean UVM report. Expected failures require the intended oracle.
set -eu
test_name=${1:-cpu01_smoke_test}
seed=${2:-1}
case "$test_name" in
  cpu01_smoke_test|cpu01_random_test|cpu01_fault_test|cpu01_reset_test|cpu01_latency_test|cpu01_mutation_test|cpu01_duplicate_retirement_mutation_test) core=cpu01; default_build=build;;
  cpu02_smoke_test|cpu02_random_test|cpu02_hazard_test|cpu02_redirect_test|cpu02_fault_test|cpu02_reset_test|cpu02_latency_test|cpu02_mutation_test|cpu02_fetch_identity_mutation_test) core=cpu02; default_build=build/cpu02;;
  cpu03_smoke_test|cpu03_random_test|cpu03_muldiv_test|cpu03_compressed_test|cpu03_cache_test|cpu03_selfmod_test|cpu03_fault_test|cpu03_reset_test|cpu03_latency_test|cpu03_mutation_test|cpu03_stale_refill_mutation_test) core=cpu03; default_build=build/cpu03;;
  cpu04_smoke_test|cpu04_csr_test|cpu04_pmp_test|cpu04_interrupt_test|cpu04_debug_test|cpu04_reset_test|cpu04_mutation_test|cpu04_denied_store_mutation_test|cpu04_duplicate_mmio_mutation_test) core=cpu04; default_build=build/cpu04;;
  *) echo "Unknown executable test: $test_name" >&2; exit 2;; esac
build=${4:-$default_build}
binary=${3:-$build/uvm/${core}_uvm}
prefix=$(printf '%s' "$core" | tr '[:lower:]' '[:upper:]')
case "$seed" in ''|*[!0-9]*) echo 'Seed must be an unsigned decimal integer' >&2; exit 2;; esac
mkdir -p "$build/results" "$build/coverage"
log="$build/results/${test_name}-seed-${seed}.log"
coverage="$build/coverage/${test_name}-seed-${seed}.dat"
python3 tools/evidence.py check-build --binary "$binary"
rm -f "$log.run.json"
rm -f "$coverage"
ulimit -c 0
if "$binary" "+UVM_TESTNAME=$test_name" +UVM_NO_RELNOTES "+verilator+seed+$seed" "+verilator+coverage+file+$coverage" >"$log" 2>&1; then
  result=0
else
  result=$?
fi
required_fatal=${prefix}_DIFF
if [ "$test_name" = cpu01_duplicate_retirement_mutation_test ]; then required_fatal=CPU01_DUPLICATE_RETIRE; fi
if [ "$test_name" = cpu02_fetch_identity_mutation_test ]; then required_fatal=CPU02_FETCH_OWNER; fi
if [ "$test_name" = cpu03_stale_refill_mutation_test ]; then required_fatal=CPU03_REFILL_OWNER; fi
if [ "$test_name" = cpu04_denied_store_mutation_test ]; then required_fatal=CPU04_DENIED_STORE; fi
if [ "$test_name" = cpu04_duplicate_mmio_mutation_test ]; then required_fatal=CPU04_MMIO_OWNER; fi
case "$test_name" in *_mutation_test) negative=1;; *) negative=0;; esac
if [ "$negative" = 1 ]; then
  rm -f "$coverage"
  # UVM's default fatal action calls $finish; Verilator --binary may therefore
  # return zero even though the UVM report contains a fatal. Check the report.
  if { [ "$result" -ne 0 ] && [ "$result" -ne 134 ]; } ||
     ! grep -q "UVM_FATAL.*\[${required_fatal}\]" "$log" ||
     ! grep -Eq '^UVM_FATAL[[:space:]]*:[[:space:]]*1$' "$log" ||
     ! grep -Eq '^UVM_ERROR[[:space:]]*:[[:space:]]*0$' "$log" ||
     grep -q "\[${prefix}_CHECKED\].*completed_cases=" "$log"; then
    cat "$log"; echo "FAIL: mutation was not rejected by $required_fatal" >&2; exit 1
  fi
  python3 tools/evidence.py record-run --binary "$binary" --log "$log" \
    --runner tools/run-uvm.sh --result expected_failure \
    --command "$binary" "+UVM_TESTNAME=$test_name" +UVM_NO_RELNOTES "+verilator+seed+$seed" "+verilator+coverage+file+$coverage"
  echo "PASS: $test_name seed=$seed rejected by $required_fatal (excluded from coverage)"
  exit 0
fi
if [ "$result" -ne 0 ]; then rm -f "$coverage"; cat "$log"; exit "$result"; fi
if grep '^UVM_WARNING.*\[' "$log" | grep -Ev '\[(NO_DPI_USED|NO_VISIT_CHECK)\]'; then
  rm -f "$coverage"
  echo 'FAIL: unexpected UVM warning (only documented no-DPI library notices are allowed)' >&2
  exit 1
fi
if ! grep -q "\[${prefix}_CHECKED\].*completed_cases=[1-9]" "$log" ||
   ! grep -Eq '^UVM_ERROR[[:space:]]*:[[:space:]]*0$' "$log" ||
   ! grep -Eq '^UVM_FATAL[[:space:]]*:[[:space:]]*0$' "$log"; then
  rm -f "$coverage"
  cat "$log"; echo 'FAIL: incomplete or non-clean UVM report' >&2; exit 1
fi
if [ ! -s "$coverage" ]; then
  echo "FAIL: missing coverage database $coverage" >&2
  exit 1
fi
python3 tools/evidence.py record-run --binary "$binary" --log "$log" --coverage "$coverage" \
  --runner tools/run-uvm.sh --result pass \
  --command "$binary" "+UVM_TESTNAME=$test_name" +UVM_NO_RELNOTES "+verilator+seed+$seed" "+verilator+coverage+file+$coverage"
grep -E "\[${prefix}_(CHECKED|COVERAGE|PIPELINE)\]" "$log"
echo "PASS: $test_name seed=$seed"
