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
obj_dir/litmus/sim: $(FULL) $(strip $(file <matrix.f)) rtl/cpu24_offload.sv tb/cpu21_history.sv tb/cpu24_litmus_tb.sv tb/dram.svh
	mkdir -p $(@D)
	$(BUILD) --hierarchical $(filter %.sv,$^) --top-module cpu24_litmus_tb --Mdir $(@D) -o sim
litmus: obj_dir/litmus/sim
	$<
	$< +POWER
	$< +MIGRATE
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
	  +incdir+$(UVM_HOME)/src $(UVM_HOME)/src/uvm_pkg.sv -f matrix.f verification/uvm/cpu24_uvm_top.sv \
	  --top-module cpu24_uvm_top --Mdir $(@D) -o sim
	python3 verification/group_uvm.py $(@D)
	$(MAKE) -C $(@D) -f Vcpu24_uvm_top.mk -j1 OPT_FAST=-O0 OPT_SLOW=-O0
uvm: obj_dir/uvm/sim
	$< +verilator+coverage+file+obj_dir/uvm.dat

.PHONY: formal system-lint
formal:
	python3 verification/formal/check.py
system-lint:
	$(VERILATOR) --lint-only --replication-limit 16384 --unroll-count 4 -GT=4 -f system.f --top-module cpu24_system
.PHONY: mutations
mutations:
	VERILATOR=$(VERILATOR) JOBS=$(JOBS) python3 verification/mutations.py
