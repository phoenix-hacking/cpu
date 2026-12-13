VERILATOR ?= verilator
JOBS ?= 2
UVM_HOME ?= $(abspath ../../.tools/uvm)
export MAKEFILES := $(strip $(MAKEFILES) $(abspath verification/hierarchy.mk))
BUILD = $(VERILATOR) --binary --assert --timing -j $(JOBS) --unroll-count 4 -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' --output-groups 48 --output-groups-size 4194304 --output-split-cfuncs 500
FULL := $(strip $(file <cluster.f))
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
	$<
	$< +MOVE
obj_dir/litmus/sim: $(strip $(file <rtl.f)) tb/cpu21_history.sv tb/cpu24_litmus_tb.sv tb/dram.svh
	mkdir -p $(@D)
	$(BUILD) --hierarchical --replication-limit 16384 $(filter %.sv,$^) --top-module cpu24_litmus_tb --Mdir $(@D) -o sim
litmus: obj_dir/litmus/sim
	$<
	$< +POWER
	$< +MIGRATE
	$< +MIGRATE +POWER
	$< +CONTEXT
	$< +RATE=1
	$< +RATE=4
test: litmus

CONTROL := rtl/cpu24_pkg.sv rtl/cpu24_cap_rom.sv rtl/cpu24_migration.sv rtl/cpu24_power.sv
.PHONY: control images
control: obj_dir/control/sim
	$<
obj_dir/control/sim: $(CONTROL) tb/cpu24_control_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) --binary --timing --assert --replication-limit 16384 -j $(JOBS) $^ --top-module cpu24_control_tb --Mdir $(@D) -o sim
images:
	sh tb/assemble.sh
test: control

MATRIX := $(strip $(file <matrix.f))
.PHONY: matrix lint
obj_dir/m%/sim: $(MATRIX) tb/cpu24_matrix_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) --binary --timing --assert -MAKEFLAGS "OPT_FAST=-O0" -j $(JOBS) $^ -GTILE=$* --top-module cpu24_matrix_tb --Mdir $(@D) -o sim
matrix: obj_dir/m2/sim obj_dir/m1/sim
	@set -e; for t in 1 2; do for s in 24 702; do obj_dir/m$$t/sim +SEED=$$s; done; done
lint:
	$(VERILATOR) --lint-only -Wall -Wno-UNUSEDSIGNAL -f matrix.f --top-module cpu24_matrix
test: matrix

.PHONY: uvm
obj_dir/uvm/sim: $(MATRIX) verification/uvm/cpu24_uvm_top.sv $(UVM_HOME)/src/uvm_pkg.sv verification/group_uvm.py
	mkdir -p $(@D)
	rm -f $(@D)/Vcpu24_uvm_top_classes.mk $(@D)/Vcpu24_uvm_top__verFiles.dat
	$(VERILATOR) --cc --main --exe --timing --assert --output-split-cfuncs 500 \
	  --coverage-user -Wno-lint -Wno-style -Wno-TIMESCALEMOD -Wno-PINMISSING +define+UVM_NO_DPI \
	  +incdir+$(UVM_HOME)/src $(UVM_HOME)/src/uvm_pkg.sv -f uvm.f \
	  --top-module cpu24_uvm_top --Mdir $(@D) -o sim
	python3 verification/group_uvm.py $(@D)
	$(MAKE) -C $(@D) -f Vcpu24_uvm_top.mk -j1 OPT_FAST=-O0 OPT_SLOW=-O0
uvm: obj_dir/uvm/sim
	rm -f obj_dir/uvm.dat
	$< +verilator+coverage+file+obj_dir/uvm.dat
	python3 verification/cross.py

.PHONY: formal system-lint
formal:
	python3 verification/formal/check.py
system-lint:
	python3 verification/islands.py
.PHONY: mutations
mutations:
	VERILATOR=$(VERILATOR) JOBS=$(JOBS) python3 verification/mutations.py

.NOTPARALLEL:
.PHONY: wave1 wave2 wave3 regress report
wave1: lint control matrix
wave2: wave1 system-lint formal uvm mutations
wave3: images litmus scale kernel
regress: wave2 wave3
report:
	python3 verification/report.py
.PHONY: boundary
boundary: obj_dir/boundary/sim
	$<
obj_dir/boundary/sim: rtl/cpu24_pkg.sv rtl/cpu24_queue.sv tb/cpu24_boundary_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) $^ --top-module cpu24_boundary_tb --Mdir $(@D) -o sim
test wave1: boundary

.PHONY: pools replay
obj_dir/pool%/sim: $(strip $(file <rtl.f)) tb/cpu21_history.sv tb/cpu24_litmus_tb.sv tb/dram.svh
	mkdir -p $(@D)
	$(BUILD) --hierarchical --replication-limit 16384 $(filter %.sv,$^) -GBIG=$* --top-module cpu24_litmus_tb --Mdir $(@D) -o sim
pools: obj_dir/pool0/sim obj_dir/pool4/sim
	@set -e; for n in 0 4; do obj_dir/pool$$n/sim +RATE=2; obj_dir/pool$$n/sim +MIGRATE; done
wave3: pools
replay:
	python3 verification/report.py --replay

.PHONY: protection
protection: obj_dir/protection/sim
	$<
obj_dir/protection/sim: rtl/cpu24_pkg.sv rtl/cpu24_dma.sv tb/cpu24_dma_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) $^ --top-module cpu24_dma_tb --Mdir $(@D) -o sim
test wave1: protection

CPU := $(strip $(file <cpu.f))
VM := $(filter %_vm_pkg.sv %_l2_tlb.sv %_ptw_cluster.sv,$(CPU))
.PHONY: inherit
obj_dir/old%/sim: $(CPU) tb/cpu24_inherited_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) --cc --main --exe --timing --assert --unroll-count 4 --output-groups 48 --output-groups-size 4194304 --output-split-cfuncs 500 \
	  -Wno-PINMISSING $^ "-GCOMPACT=1'b$*" --top-module cpu24_inherited_tb --Mdir $(@D) -o sim
	$(MAKE) -C $(@D) -f Vcpu24_inherited_tb.mk -j$(JOBS) OPT_FAST=-O0 OPT_SLOW=-O0
obj_dir/vm/sim: $(VM) tb/cpu21_smp_vm_tb.sv
	mkdir -p $(@D)
	$(BUILD) $^ --top-module cpu21_smp_vm_tb --Mdir $(@D) -o sim
inherit: obj_dir/vm/sim obj_dir/old0/sim obj_dir/old1/sim
	@set -e; for s in 22 71 2026; do obj_dir/vm/sim +SEED=$$s; done
	@set -e; for i in 0 1; do for s in 1 42; do obj_dir/old$$i/sim +SEED=$$s; done; done
wave2: inherit

.PHONY: recovery
obj_dir/recovery/sim: $(strip $(file <rtl.f)) tb/cpu21_history.sv tb/cpu24_recovery_tb.sv tb/dram.svh
	mkdir -p $(@D)
	$(BUILD) --hierarchical --replication-limit 16384 $(filter %.sv,$^) --top-module cpu24_recovery_tb --Mdir $(@D) -o sim
recovery: obj_dir/recovery/sim
	@set -e; for i in 0 1 2 3 4 5; do $< +MODE=$$i; done
wave3: recovery
