SHELL := /bin/sh
.DEFAULT_GOAL := help
CPU ?= 1
SEED ?= 1
JOBS ?= 2
TEST ?= cpu01_smoke_test
VERILATOR ?= $(if $(wildcard .tools/python/verilator/bin/verilator),$(abspath .tools/python/verilator/bin/verilator),verilator)
VERILATOR_COVERAGE ?= $(if $(findstring /,$(VERILATOR)),$(dir $(VERILATOR))verilator_coverage,verilator_coverage)
UVM_HOME ?= $(abspath .tools/uvm)
VERILATOR_SOLVER ?= $(if $(wildcard .tools/python/bin/z3),$(abspath .tools/python/bin/z3),z3) --in
export VERILATOR_SOLVER
RTL := rtl/cpu01_pkg.sv rtl/rv32i_decode.sv rtl/rv32i_alu.sv rtl/cpu01_core.sv
FAST := $(RTL) tb/cpu01_ref_pkg.sv tb/cpu01_tb.sv
UVM := $(RTL) tb/cpu01_ref_pkg.sv verification/uvm/cpu01_uvm_if.sv verification/uvm/cpu01_program_pkg.sv verification/uvm/cpu01_uvm_pkg.sv verification/uvm/cpu01_uvm_top.sv

.PHONY: help bootstrap guard lint test fast-regress uvm uvm-regress regress report coverage plan curriculum-check clean
help:
	@echo 'make bootstrap          Install pinned optional Linux x86_64 tools locally'
	@echo 'make test CPU=1 SEED=1   Fast SV regression and independent retirement model'
	@echo 'make uvm TEST=cpu01_random_test SEED=42   UVM test with assertions/coverage'
	@echo 'make regress            Fast suite, UVM scenario suite, seeds, checker mutation'
	@echo 'make coverage           Merge successful UVM coverage and annotate RTL'
	@echo 'make plan CPU=16         Read that CPU verification suite specification'
	@echo 'make curriculum-check   Check all 28 lessons and verification plans'
	@echo 'Only CPU1 currently has executable RTL. Other CPU test requests fail explicitly.'
bootstrap:
	sh tools/bootstrap.sh
guard:
	@case '$(CPU)' in 1|01) ;; *) echo 'CPU$(CPU) RTL and executable verification are not implemented. Use make plan CPU=$(CPU).' >&2; exit 2;; esac
lint: guard
	$(VERILATOR) --lint-only --assert -Wall --top-module cpu01_core $(RTL)
build/fast/cpu01_tb: $(FAST)
	@mkdir -p build/fast
	$(VERILATOR) --binary --timing --assert --trace -Wall -j $(JOBS) --top-module cpu01_tb --Mdir build/fast -o cpu01_tb $(FAST) > build/fast-build.log 2>&1 || { tail -80 build/fast-build.log; exit 1; }
test: guard lint build/fast/cpu01_tb
	@mkdir -p build/results
	@build/fast/cpu01_tb +SEED=$(SEED) > build/results/fast-seed-$(SEED).log 2>&1 || { cat build/results/fast-seed-$(SEED).log; exit 1; }
	@tail -8 build/results/fast-seed-$(SEED).log
fast-regress: guard lint build/fast/cpu01_tb
	sh tools/run-fast-regress.sh
build/uvm/cpu01_uvm: $(UVM)
	@test -f '$(UVM_HOME)/src/uvm_pkg.sv' || { echo 'Missing UVM 2020.3.2. Run make bootstrap or set UVM_HOME.' >&2; exit 2; }
	@mkdir -p build/uvm
	$(VERILATOR) --binary --timing --assert --coverage --trace -j $(JOBS) --output-groups 64 --output-groups-size 33554432 -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD +define+UVM_NO_DPI +incdir+$(UVM_HOME)/src $(UVM_HOME)/src/uvm_pkg.sv $(UVM) --top-module cpu01_uvm_top --Mdir build/uvm -o cpu01_uvm > build/uvm-build.log 2>&1 || { tail -80 build/uvm-build.log; exit 1; }
uvm: guard lint build/uvm/cpu01_uvm
	sh tools/run-uvm.sh $(TEST) $(SEED)
uvm-regress: guard lint build/uvm/cpu01_uvm
	@mkdir -p build/coverage
	@rm -f build/coverage/*.dat
	@set -e; for test in cpu01_smoke_test cpu01_random_test cpu01_fault_test cpu01_reset_test cpu01_latency_test; do \
	  for seed in 1 42; do sh tools/run-uvm.sh $$test $$seed; done; \
	done
	sh tools/run-uvm.sh cpu01_mutation_test 1
regress: fast-regress uvm-regress curriculum-check
report:
	python3 tools/report-results.py
coverage:
	@test -n "$$(find build/coverage -name '*.dat' -print 2>/dev/null)" || { echo 'Run make uvm-regress first.' >&2; exit 2; }
	$(VERILATOR_COVERAGE) --write build/coverage-merged.dat build/coverage/*.dat
	$(VERILATOR_COVERAGE) --annotate build/coverage-annotated build/coverage-merged.dat
plan:
	@case '$(CPU)' in ''|*[!0-9]*) echo 'CPU must be 1 through 28' >&2; exit 2;; esac; \
	  test '$(CPU)' -ge 1 && test '$(CPU)' -le 28 || exit 2; \
	  num=$$(echo '$(CPU)' | sed 's/^0*//'); core=$$(printf 'cpu%02d' "$$num"); cat "cores/$$core/verification.md"
curriculum-check:
	sh tools/check-curriculum.sh
clean:
	rm -rf build
