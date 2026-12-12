.DEFAULT_GOAL := help
ifneq ($(wildcard ../../tools/evidence.py),)
.PHONY: boundary hardware-check isolated-uvm flat-check
boundary hardware-check isolated-uvm flat-check:
	$(MAKE) -C ../.. CPU=4 $@

# Run this CPU from its own folder; tool installation and build output are shared.
.PHONY: help bootstrap lint test fast-regress uvm uvm-regress regress coverage report plan curriculum-check unit-test soc-test soc-regress
help bootstrap lint test fast-regress uvm uvm-regress regress coverage report plan curriculum-check unit-test soc-test soc-regress:
	$(MAKE) -C ../.. CPU=4 $@
else
.PHONY: help lint test uvm
help:
	@echo "Use make local-lint, local-fast or local-uvm with VERILATOR and UVM_HOME"
lint: local-lint
test: local-fast
uvm: local-uvm
endif

# This file and the ordered file lists travel with the CPU folder.
include tops.mk
VERILATOR ?= $(if $(wildcard ../../.tools/python/verilator/bin/verilator),$(abspath ../../.tools/python/verilator/bin/verilator),verilator)
UVM_HOME ?= $(abspath ../../.tools/uvm)
VERILATOR_SOLVER ?= $(if $(wildcard ../../.tools/python/bin/z3),$(abspath ../../.tools/python/bin/z3),z3) --in
export VERILATOR_SOLVER
JOBS ?= 2
SEED ?= 1
ARGS ?=
UVM_SRC := $(abspath $(UVM_HOME))/src
BUILD_FLAGS := --binary --timing --assert +define+CPU_STANDALONE -j $(JOBS) \
	--output-split-cfuncs 500 --output-groups 32 --output-groups-size 8388608 \
	-MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' -Wno-fatal -Wno-TIMESCALEMOD

.PHONY: local-lint local-fast local-uvm local-hardware
local-hardware:
	$(VERILATOR) --lint-only -DSYNTHESIS -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM --top-module $(RTL_TOP) -f rtl.f

local-lint:
	$(VERILATOR) --lint-only --assert -Wall --top-module $(RTL_TOP) -f rtl.f

local-fast:
	mkdir -p obj_dir/fast
	$(VERILATOR) $(BUILD_FLAGS) -f fast.f --top-module $(FAST_TOP) --Mdir obj_dir/fast -o sim
	obj_dir/fast/sim +SEED=$(SEED) $(ARGS) > obj_dir/fast/run.log 2>&1 || { cat obj_dir/fast/run.log; exit 1; }
	grep -E '^PASS CPU04([[:space:]]|$$)' obj_dir/fast/run.log

local-uvm:
	mkdir -p obj_dir/uvm
	$(VERILATOR) $(BUILD_FLAGS) --coverage-user +define+UVM_NO_DPI +incdir+$(UVM_SRC) $(UVM_SRC)/uvm_pkg.sv \
		-f uvm.f --top-module $(UVM_TOP) --Mdir obj_dir/uvm -o sim
	obj_dir/uvm/sim +UVM_TESTNAME=$(TEST) +UVM_NO_RELNOTES +verilator+seed+$(SEED) \
		+verilator+coverage+file+obj_dir/uvm/coverage.dat $(ARGS) > obj_dir/uvm/run.log 2>&1 || { cat obj_dir/uvm/run.log; exit 1; }
	grep -E '^UVM_INFO .*\[CPU04_CHECKED\] completed_cases=[1-9]' obj_dir/uvm/run.log
	grep -E '^UVM_ERROR[[:space:]]*:[[:space:]]*0[[:space:]]*$$' obj_dir/uvm/run.log
	grep -E '^UVM_FATAL[[:space:]]*:[[:space:]]*0[[:space:]]*$$' obj_dir/uvm/run.log
