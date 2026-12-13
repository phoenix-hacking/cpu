VERILATOR ?= verilator
JOBS ?= 3
UVM_HOME ?= $(abspath ../../.tools/uvm)
export MAKEFILES := $(strip $(MAKEFILES) $(abspath verification/hierarchy.mk))
BUILD = $(VERILATOR) --binary --assert --timing -j $(JOBS) --unroll-count 4 -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' --output-groups 48 --output-groups-size 4194304 --output-split-cfuncs 500
CPU := $(strip $(file <cpu.f))
VM := $(filter %_vm_pkg.sv %_l2_tlb.sv %_ptw_cluster.sv,$(CPU))
obj_dir/old/sim: $(CPU) tb/cpu21_smp_inherited_tb.sv
	mkdir -p $(@D)
	$(BUILD) -Wno-PINMISSING $^ --top-module cpu21_smp_inherited_tb --Mdir $(@D) -o sim
obj_dir/vm/sim: $(VM) tb/cpu21_smp_vm_tb.sv
	mkdir -p $(@D)
	$(BUILD) $^ --top-module cpu21_smp_vm_tb --Mdir $(@D) -o sim
inherit: obj_dir/old/sim obj_dir/vm/sim
	@set -e; for s in 1 42; do obj_dir/old/sim +SEED=$$s; done
	@set -e; for s in 22 71 2026; do obj_dir/vm/sim +SEED=$$s; done
FULL := $(strip $(file <rtl.f))
obj_dir/s%/sim: $(FULL) tb/cpu21_history.sv tb/cpu22_system_tb.sv tb/dram.svh
	mkdir -p $(@D)
	$(BUILD) --hierarchical $(filter %.sv,$^) -GT=$* --top-module cpu22_system_tb --Mdir $(@D) -o sim
kernel: obj_dir/s4/sim
	@set -e; for n in 0 7; do python3 kernel/run.py "$(GUEST_PATH)" $$n; done
scale: obj_dir/s64/sim
	$<
obj_dir/litmus/sim: $(FULL) tb/cpu21_history.sv tb/cpu22_litmus_tb.sv tb/dram.svh
	mkdir -p $(@D)
	$(BUILD) --hierarchical $(filter %.sv,$^) --top-module cpu22_litmus_tb --Mdir $(@D) -o sim
litmus: obj_dir/litmus/sim tb/litmus.hex
	$<
images:
	sh tb/assemble.sh
wave3: litmus images
GUEST_PATH := $(GUEST_DIR)
.NOTPARALLEL:
obj_dir/uvm/sim: $(strip $(file <ras.f)) tb/cpu26_uvm_top.sv $(UVM_HOME)/src/uvm_pkg.sv verification/group_uvm.py
	mkdir -p $(@D)
	rm -f $(@D)/Vcpu26_uvm_top_classes.mk $(@D)/Vcpu26_uvm_top__verFiles.dat
	$(VERILATOR) --cc --main --exe --timing --assert --output-split-cfuncs 500 \
	  --coverage-user -Wno-lint -Wno-style -Wno-TIMESCALEMOD -Wno-PINMISSING +define+UVM_NO_DPI \
	  +incdir+$(UVM_HOME)/src $(UVM_HOME)/src/uvm_pkg.sv -f ras.f tb/cpu26_uvm_top.sv \
	  --top-module cpu26_uvm_top --Mdir $(@D) -o sim
	python3 verification/group_uvm.py $(@D)
	$(MAKE) -C $(@D) -f Vcpu26_uvm_top.mk -j1 OPT_FAST=-O0 OPT_SLOW=-O0
uvm: obj_dir/uvm/sim
	$< +verilator+coverage+file+obj_dir/uvm.dat

RAS := $(strip $(file <ras.f))
FAST = $(VERILATOR) --binary --timing --assert -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0'
obj_dir/%/run: tb/cpu26_%_tb.sv $(RAS)
	mkdir -p $(@D)
	$(FAST) -f ras.f $< --top cpu26_$*_tb --Mdir $(@D) -o run
memory: obj_dir/memory/run
	$<
formal:
	python3 verification/formal/prove.py
CORE := $(strip $(file <platform.f))
obj_dir/s64/sim: $(CORE) tb/cpu21_history.sv tb/cpu22_system_tb.sv tb/dram.svh
	mkdir -p $(@D)
	$(BUILD) --hierarchical -DCPU26_PLATFORM $(filter %.sv,$^) -GT=64 --top-module cpu22_system_tb --Mdir $(@D) -o sim
migrate: obj_dir/s64/sim
	$< +MOVE +CORRECT
stop: obj_dir/s64/sim
	@set -e; for site in 1 2 3 4; do for cycle in 10 24 50; do $< +CHECK=$$site +AT=$$cycle; done; done
