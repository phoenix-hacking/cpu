VERILATOR ?= verilator
UVM_HOME ?= $(abspath ../../.tools/uvm)
JOBS ?= 2
SEED ?= 20
BUILD := --binary --timing --assert -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' \
         --output-groups 24 --output-groups-size 4194304 --output-split-cfuncs 500
.DEFAULT_GOAL := test
.PHONY: lint test uvm wave1 wave2 regress check rtl-mutation
lint:
	$(VERILATOR) --lint-only -Wall -Wno-UNUSEDSIGNAL -DSYNTHESIS -f rtl.f --top-module cpu20_core
test: obj_dir/fast/sim
	$< +SEED=$(SEED) +WAVE=2
uvm: obj_dir/uvm/sim
	$< +verilator+coverage+file+obj_dir/uvm/cache.dat
obj_dir/fast/sim: fast.f $(strip $(file <fast.f)) Makefile
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) -j $(JOBS) -f fast.f --top-module cpu20_tb --Mdir $(@D) -o sim
obj_dir/uvm/sim: uvm.f $(strip $(file <uvm.f)) Makefile $(UVM_HOME)/src/uvm_pkg.sv
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) -j 1 --coverage-user -Wno-lint -Wno-style -Wno-TIMESCALEMOD \
	  +define+UVM_NO_DPI +incdir+$(UVM_HOME)/src $(UVM_HOME)/src/uvm_pkg.sv \
	  -f uvm.f --top-module cpu20_uvm_top --Mdir $(@D) -o sim
.PHONY: unit-test
unit-test: obj_dir/unit/sim
	$<
obj_dir/unit/sim: unit.f $(strip $(file <unit.f)) Makefile
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) -j $(JOBS) -f unit.f --top-module cpu20_policy_tb --Mdir $(@D) -o sim
export MAKEFILES := $(strip $(MAKEFILES) $(abspath verification/hierarchy.mk))
.PHONY: system
system: obj_dir/system/sim
	$< +SEED=$(SEED) +BASELINE
	$< +SEED=$(SEED)
obj_dir/system/sim: system.f $(strip $(file <system.f)) Makefile verification/hierarchy.mk
	mkdir -p $(@D)
	rm -rf $(@D)/Vcpu20_*
	$(VERILATOR) $(BUILD) -j $(JOBS) --unroll-count 4 --hierarchical -f system.f --top-module cpu20_system_tb --Mdir $(@D) -o sim
wave1: lint obj_dir/unit/sim obj_dir/fast/sim obj_dir/uvm/sim
	python3 verification/run.py wave1 --verilator '$(VERILATOR)' --jobs $(JOBS)
wave2: lint obj_dir/unit/sim obj_dir/fast/sim obj_dir/uvm/sim obj_dir/system/sim
	python3 verification/run.py wave2 --verilator '$(VERILATOR)' --jobs $(JOBS)
rtl-mutation:
	python3 verification/run.py mutate --verilator '$(VERILATOR)' --jobs $(JOBS)
regress: wave2
check:
	python3 verification/run.py check
	python3 verification/test_archive.py
