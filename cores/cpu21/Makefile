VERILATOR ?= verilator
UVM_HOME ?= $(abspath ../../.tools/uvm)
JOBS ?= 3
SEED ?= 21
COMMON := --binary --assert --timing -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0'
.DEFAULT_GOAL := test
.PHONY: lint test uvm
lint:
	$(VERILATOR) --lint-only --assert -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -f rtl.f --top-module cpu21_core
obj_dir/fast/sim: Makefile fast.f $(strip $(file <fast.f))
	mkdir -p $(@D)
	$(VERILATOR) $(COMMON) -f fast.f --top-module cpu21_tb --Mdir $(@D) -o sim
test: obj_dir/fast/sim
	$< +SEED=$(SEED)
obj_dir/uvm/sim: Makefile uvm.f $(strip $(file <uvm.f)) $(UVM_HOME)/src/uvm_pkg.sv
	mkdir -p $(@D)
	$(VERILATOR) --binary --assert --timing --coverage-user -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' \
	  --output-groups 24 --output-groups-size 8388608 -Wno-lint -Wno-style -Wno-TIMESCALEMOD \
	  +define+UVM_NO_DPI +incdir+$(UVM_HOME)/src $(UVM_HOME)/src/uvm_pkg.sv \
	  -f uvm.f --top-module cpu21_uvm_top --Mdir $(@D) -o sim
uvm: obj_dir/uvm/sim
	$< +SEED=$(SEED) +verilator+coverage+file+obj_dir/uvm/joins.dat

export MAKEFILES := $(strip $(MAKEFILES) $(abspath verification/hierarchy.mk))
.PHONY: system
system: obj_dir/system/sim
	$< +SEED=$(SEED)
obj_dir/system/sim: Makefile system.f $(strip $(file <system.f)) verification/hierarchy.mk
	mkdir -p $(@D)
	$(VERILATOR) $(COMMON) --hierarchical --unroll-count 4 --output-split-cfuncs 500 \
	  --output-groups 64 --output-groups-size 4194304 -f system.f --top-module cpu21_system_tb --Mdir $(@D) -o sim

.PHONY: unit
unit: obj_dir/unit/sim
	$<
obj_dir/unit/sim: Makefile unit.f $(strip $(file <unit.f))
	mkdir -p $(@D)
	$(VERILATOR) $(COMMON) -f unit.f --top-module cpu21_units --Mdir $(@D) -o sim

.PHONY: wave1 wave2 check regress rtl-mutation
wave1: lint obj_dir/unit/sim obj_dir/fast/sim
	python3 verification/run.py wave1 --verilator "$(VERILATOR)"
wave2: lint obj_dir/unit/sim obj_dir/fast/sim obj_dir/system/sim obj_dir/uvm/sim
	python3 verification/run.py wave2 --verilator "$(VERILATOR)" --jobs $(JOBS)
regress: wave2
check:
	python3 verification/run.py check
	python3 verification/test_archive.py
rtl-mutation: obj_dir/fast/sim
	python3 verification/mutations.py --verilator "$(VERILATOR)" --jobs $(JOBS)
