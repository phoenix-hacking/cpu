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
obj_dir/uvm/sim: $(strip $(file <uvm.f)) tb/dram.svh $(UVM_HOME)/src/uvm_pkg.sv verification/group_uvm.py
	mkdir -p $(@D)
	rm -f $(@D)/Vcpu22_uvm_top_classes.mk $(@D)/Vcpu22_uvm_top__verFiles.dat
	$(VERILATOR) --cc --main --exe --timing --assert --output-split-cfuncs 500 \
	  --coverage-user -Wno-lint -Wno-style -Wno-TIMESCALEMOD -Wno-PINMISSING +define+UVM_NO_DPI \
	  +incdir+$(UVM_HOME)/src $(UVM_HOME)/src/uvm_pkg.sv -f uvm.f \
	  --top-module cpu22_uvm_top --Mdir $(@D) -o sim
	python3 verification/group_uvm.py $(@D)
	$(MAKE) -C $(@D) -f Vcpu22_uvm_top.mk -j1 OPT_FAST=-O0 OPT_SLOW=-O0
uvm: obj_dir/uvm/sim
	$< +verilator+coverage+file+obj_dir/uvm.dat
UNIT := $(strip $(file <unit.f))
obj_dir/n%/sim: $(UNIT) tb/cpu21_history.sv tb/cpu22_tb.sv tb/dram.svh tb/scenarios.svh
	mkdir -p $(@D)
	$(BUILD) $(filter %.sv,$^) --top-module cpu22_tb -GT=$(word 1,$(subst -, ,$*)) -GHASH=$(word 2,$(subst -, ,$*)) -GBROADCAST=$(word 3,$(subst -, ,$*)) --Mdir $(@D) -o sim
.DEFAULT_GOAL := test
.NOTPARALLEL:
.PHONY: test lint wave1 wave2 wave3 uvm inherit rtl-mutation formal kernel guest scale migrate report regress g001
SEED ?= 22
export VERILATOR JOBS
test: obj_dir/n8-0-0/sim
	$< +SEED=$(SEED)
lint:
	$(VERILATOR) --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -DSYNTHESIS -f unit.f --top-module cpu22_numa
wave1: lint test obj_dir/n8-1-0/sim obj_dir/n8-0-1/sim
	obj_dir/n8-1-0/sim +SEED=$(SEED)
	obj_dir/n8-0-1/sim +SEED=$(SEED)
wave2: wave1 obj_dir/n64-0-0/sim obj_dir/n64-1-0/sim inherit uvm formal rtl-mutation
	obj_dir/n64-0-0/sim +SEED=$(SEED)
	obj_dir/n64-1-0/sim +SEED=$(SEED)
formal:
	python3 verification/formal/check.py
rtl-mutation:
	python3 verification/mutations.py
migrate: obj_dir/s64/sim
	$< +MOVE
guest:
	@test -n "$(LINUX_TAR)" || { echo 'Set LINUX_TAR to the Linux 6.12.60 tar.xz archive or pass GUEST_DIR to kernel'; exit 2; }
	bash kernel/build.sh "$(LINUX_TAR)" obj_dir/guest
ifeq ($(strip $(GUEST_DIR)),)
GUEST_PATH := obj_dir/guest/build
$(GUEST_PATH)/cpu22.hex:
	$(MAKE) guest
kernel: $(GUEST_PATH)/cpu22.hex
else
GUEST_PATH := $(GUEST_DIR)
endif
wave3: scale migrate kernel
g001: inherit formal uvm wave3
regress: wave2 wave3
report:
	python3 verification/report.py
.PHONY: litmus images
obj_dir/litmus/sim: $(FULL) tb/cpu21_history.sv tb/cpu22_litmus_tb.sv tb/dram.svh
	mkdir -p $(@D)
	$(BUILD) --hierarchical $(filter %.sv,$^) --top-module cpu22_litmus_tb --Mdir $(@D) -o sim
litmus: obj_dir/litmus/sim tb/litmus.hex
	$<
images:
	sh tb/assemble.sh
wave3: litmus images
.PHONY: replay
replay:
	GUEST_DIR="$(GUEST_DIR)" LINUX_TAR="$(LINUX_TAR)" python3 verification/replay.py
