.DEFAULT_GOAL := help
ifneq ($(wildcard ../../tools/evidence.py),)
.PHONY: boundary hardware-check isolated-uvm isolated-fullcore-uvm flat-check
boundary hardware-check isolated-uvm isolated-fullcore-uvm flat-check:
	$(MAKE) -C ../.. CPU=14 $@

# Keep CPU14 commands available from its own curriculum directory.
.PHONY: help lint test unit-test wave1 wave2 wave3 formal uvm uvm-regress coverage bootstrap14 bootstrap14-formal regress report plan graduation banked-cache
help lint test unit-test wave1 wave2 wave3 formal uvm uvm-regress coverage bootstrap14 bootstrap14-formal regress report plan graduation banked-cache:
	$(MAKE) -C ../.. $@ CPU=14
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
	grep -E '^CPU14_W3_CORE_PASS([[:space:]]|$$)' obj_dir/fast/run.log

local-uvm:
	mkdir -p obj_dir/uvm
	$(VERILATOR) $(BUILD_FLAGS) --coverage-user +define+UVM_NO_DPI +incdir+$(UVM_SRC) $(UVM_SRC)/uvm_pkg.sv \
		-f uvm.f --top-module $(UVM_TOP) --Mdir obj_dir/uvm -o sim
	obj_dir/uvm/sim +UVM_TESTNAME=$(TEST) +UVM_NO_RELNOTES +verilator+seed+$(SEED) \
		+verilator+coverage+file+obj_dir/uvm/coverage.dat +SEED=$(SEED) +MODE=0 +READ_PORTS=2 +REMOTE_PORTS=2 +LOCAL_LATENCY=1 +REMOTE_LATENCY=2 +STEERING=0 +WRITE_PORTS=2 $(ARGS) > obj_dir/uvm/run.log 2>&1 || { cat obj_dir/uvm/run.log; exit 1; }
	grep -E '^UVM_INFO .*\[CPU14_W3_UVM_PASS\] rename_cases=[1-9]' obj_dir/uvm/run.log
	grep -E '^UVM_ERROR[[:space:]]*:[[:space:]]*0[[:space:]]*$$' obj_dir/uvm/run.log
	grep -E '^UVM_FATAL[[:space:]]*:[[:space:]]*0[[:space:]]*$$' obj_dir/uvm/run.log
