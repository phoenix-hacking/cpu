SHELL := /bin/sh
.DEFAULT_GOAL := help
CPU ?= 1
SEED ?= 1
JOBS ?= 2
CORE := $(if $(filter 2 02,$(CPU)),cpu02,cpu01)
BUILD := build$(if $(filter cpu02,$(CORE)),/cpu02)
TEST ?= $(CORE)_smoke_test
VERILATOR ?= $(if $(wildcard .tools/python/verilator/bin/verilator),$(abspath .tools/python/verilator/bin/verilator),verilator)
VERILATOR_COVERAGE ?= $(if $(findstring /,$(VERILATOR)),$(dir $(VERILATOR))verilator_coverage,verilator_coverage)
UVM_HOME ?= $(abspath .tools/uvm)
VERILATOR_SOLVER ?= $(if $(wildcard .tools/python/bin/z3),$(abspath .tools/python/bin/z3),z3) --in
export VERILATOR_SOLVER
COMMON_RTL := rtl/cpu01_pkg.sv rtl/rv32i_decode.sv rtl/rv32i_alu.sv
RTL := $(COMMON_RTL) $(if $(filter cpu02,$(CORE)),rtl/cpu02_pkg.sv) rtl/$(CORE)_core.sv
FAST := $(RTL) tb/cpu01_ref_pkg.sv tb/$(CORE)_tb.sv
UVM := $(RTL) tb/cpu01_ref_pkg.sv verification/uvm/$(CORE)_uvm_if.sv verification/uvm/cpu01_program_pkg.sv verification/uvm/$(CORE)_uvm_pkg.sv verification/uvm/$(CORE)_uvm_top.sv
FAST_BIN := $(BUILD)/fast/$(CORE)_tb
UVM_BIN := $(BUILD)/uvm/$(CORE)_uvm
UVM_TESTS := smoke random $(if $(filter cpu02,$(CORE)),hazard redirect) fault reset latency

.PHONY: help bootstrap guard lint test fast-regress uvm uvm-regress rtl-mutation regress regress-all report coverage plan curriculum-check clean
help:
	@echo 'make bootstrap          Install pinned Linux x86_64 tools locally'
	@echo 'make test CPU=2 SEED=1   Fast SV regression and independent retirement model'
	@echo 'make uvm CPU=2 TEST=cpu02_hazard_test SEED=42   UVM with assertions/coverage'
	@echo 'make regress CPU=2      Fast suite, UVM scenarios, seeds and mutations'
	@echo 'make regress-all        Run CPU1 and CPU2 regressions sequentially'
	@echo 'make coverage CPU=2     Merge successful UVM coverage and annotate source'
	@echo 'make report CPU=2       Record checked results and source/log hashes'
	@echo 'make plan CPU=16        Read that CPU verification suite specification'
	@echo 'make curriculum-check  Check all 28 lessons and verification plans'
	@echo 'CPU1 and CPU2 have executable RTL. Other CPU test requests fail explicitly.'
bootstrap:
	sh tools/bootstrap.sh
guard:
	@case '$(CPU)' in 1|01|2|02) ;; *) echo 'CPU$(CPU) RTL and executable verification are not implemented. Use make plan CPU=$(CPU).' >&2; exit 2;; esac
lint: guard
	$(VERILATOR) --lint-only --assert -Wall --top-module $(CORE)_core $(RTL)
$(FAST_BIN): $(FAST) | guard
	@mkdir -p $(BUILD)/fast
	python3 tools/evidence.py begin-build --cpu $(CPU) --tier fast --binary $(FAST_BIN) --verilator '$(VERILATOR)'
	$(VERILATOR) --binary --timing --assert --trace -Wall -j $(JOBS) --top-module $(CORE)_tb --Mdir $(BUILD)/fast -o $(CORE)_tb $(FAST) > $(BUILD)/fast-build.log 2>&1 || { tail -80 $(BUILD)/fast-build.log; exit 1; }
	python3 tools/evidence.py finish-build --binary $(FAST_BIN)
test: guard lint $(FAST_BIN)
	sh tools/run-fast.sh $(CORE) $(FAST_BIN) $(BUILD)/results/fast-seed-$(SEED).log +SEED=$(SEED)
fast-regress: guard lint $(FAST_BIN)
	sh tools/run-fast-regress.sh $(FAST_BIN) $(BUILD)/results
$(UVM_BIN): $(UVM) | guard
	@test -f '$(UVM_HOME)/src/uvm_pkg.sv' || { echo 'Missing UVM 2020.3.2. Run make bootstrap or set UVM_HOME.' >&2; exit 2; }
	@mkdir -p $(BUILD)/uvm
	python3 tools/evidence.py begin-build --cpu $(CPU) --tier uvm --binary $(UVM_BIN) --verilator '$(VERILATOR)' --uvm-home '$(UVM_HOME)'
	$(VERILATOR) --binary --timing --assert --coverage --trace -j $(JOBS) --output-groups 64 --output-groups-size 33554432 -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD +define+UVM_NO_DPI +incdir+$(UVM_HOME)/src $(UVM_HOME)/src/uvm_pkg.sv $(UVM) --top-module $(CORE)_uvm_top --Mdir $(BUILD)/uvm -o $(CORE)_uvm > $(BUILD)/uvm-build.log 2>&1 || { tail -80 $(BUILD)/uvm-build.log; exit 1; }
	python3 tools/evidence.py finish-build --binary $(UVM_BIN)
uvm: guard lint $(UVM_BIN)
	sh tools/run-uvm.sh $(TEST) $(SEED) $(UVM_BIN) $(BUILD)
uvm-regress: guard lint $(UVM_BIN)
	@mkdir -p $(BUILD)/coverage
	@rm -f $(BUILD)/coverage/*.dat
	@set -e; for test in $(addprefix $(CORE)_,$(addsuffix _test,$(UVM_TESTS))); do \
	  for seed in 1 42; do sh tools/run-uvm.sh $$test $$seed $(UVM_BIN) $(BUILD); done; \
	done
	sh tools/run-uvm.sh $(CORE)_mutation_test 1 $(UVM_BIN) $(BUILD)
	@if test '$(CORE)' = cpu02; then sh tools/run-uvm.sh cpu02_fetch_identity_mutation_test 1 $(UVM_BIN) $(BUILD); fi
rtl-mutation: guard
	@test '$(CORE)' = cpu02 || { echo 'Automated RTL mutations currently target CPU2. CPU1 checker mutation is in uvm-regress.' >&2; exit 2; }
	python3 tools/check-cpu02-mutations.py --verilator '$(VERILATOR)' --jobs $(JOBS)
regress: fast-regress uvm-regress $(if $(filter cpu02,$(CORE)),rtl-mutation) curriculum-check
regress-all:
	$(MAKE) regress CPU=1
	$(MAKE) regress CPU=2
report: guard
	python3 tools/report-results.py --cpu $(CPU)
coverage: guard
	@test -n "$$(find $(BUILD)/coverage -name '*.dat' -print 2>/dev/null)" || { echo 'Run make uvm-regress first.' >&2; exit 2; }
	python3 tools/evidence.py check-coverage --binary $(UVM_BIN) --directory $(BUILD)/coverage
	$(VERILATOR_COVERAGE) --write $(BUILD)/coverage-merged.dat $(BUILD)/coverage/*.dat
	$(VERILATOR_COVERAGE) --annotate $(BUILD)/coverage-annotated $(BUILD)/coverage-merged.dat
plan:
	@case '$(CPU)' in ''|*[!0-9]*) echo 'CPU must be 1 through 28' >&2; exit 2;; esac; \
	  test '$(CPU)' -ge 1 && test '$(CPU)' -le 28 || exit 2; \
	  num=$$(echo '$(CPU)' | sed 's/^0*//'); core=$$(printf 'cpu%02d' "$$num"); cat "cores/$$core/verification.md"
curriculum-check:
	sh tools/check-curriculum.sh
clean:
	rm -rf build
