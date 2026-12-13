VERILATOR ?= verilator
JOBS ?= 2
UVM_HOME ?= $(abspath ../../.tools/uvm)
export MAKEFILES := $(strip $(MAKEFILES) $(abspath verification/hierarchy.mk))
BUILD = $(VERILATOR) --binary --assert --timing -j $(JOBS) --unroll-count 4 -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' --output-groups 48 --output-groups-size 4194304 --output-split-cfuncs 500
FULL := $(strip $(file <rtl.f))
.DEFAULT_GOAL := test
.PHONY: test kernel scale litmus guest
obj_dir/s%/sim: $(FULL) tb/cpu21_history.sv tb/cpu24_system_tb.sv tb/dram.svh
	mkdir -p $(@D)
	$(BUILD) --hierarchical $(filter %.sv,$^) -GT=$* --top-module cpu24_system_tb --Mdir $(@D) -o sim
GUEST_DIR ?= obj_dir/guest/build
guest:
	bash kernel/build.sh "$(LINUX_TAR)" obj_dir/guest
kernel: obj_dir/s4/sim
	@set -e; for n in 0 7; do python3 kernel/run.py "$(GUEST_DIR)" $$n; done
scale: obj_dir/s64/sim
	$< +MOVE
obj_dir/litmus/sim: $(FULL) tb/cpu21_history.sv tb/cpu24_litmus_tb.sv tb/dram.svh
	mkdir -p $(@D)
	$(BUILD) --hierarchical $(filter %.sv,$^) --top-module cpu24_litmus_tb --Mdir $(@D) -o sim
litmus: obj_dir/litmus/sim
	$<
	$< +POWER
test: litmus
