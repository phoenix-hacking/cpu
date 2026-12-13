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
FULL := $(filter-out rtl/cpu25_device.sv rtl/cpu25_telemetry.sv,$(strip $(file <rtl.f)))
obj_dir/s%/sim: $(FULL) tb/cpu21_history.sv tb/cpu25_system_tb.sv tb/dram.svh
	mkdir -p $(@D)
	$(BUILD) --hierarchical $(filter %.sv,$^) -GT=$* --top-module cpu25_system_tb --Mdir $(@D) -o sim
kernel: obj_dir/s4/sim
	@set -e; for n in 0 7; do python3 kernel/run.py "$(GUEST_PATH)" $$n; done
scale: obj_dir/s64/sim
	$<
obj_dir/uvm/sim: $(strip $(file <uvm.f)) tb/dram.svh $(UVM_HOME)/src/uvm_pkg.sv verification/group_uvm.py
	mkdir -p $(@D)
	rm -f $(@D)/Vcpu25_uvm_top_classes.mk $(@D)/Vcpu25_uvm_top__verFiles.dat
	$(VERILATOR) --cc --main --exe --timing --assert --output-split-cfuncs 500 \
	  --coverage-user -Wno-lint -Wno-style -Wno-TIMESCALEMOD -Wno-PINMISSING +define+UVM_NO_DPI \
	  +incdir+$(UVM_HOME)/src $(UVM_HOME)/src/uvm_pkg.sv -f uvm.f \
	  --top-module cpu25_uvm_top --Mdir $(@D) -o sim
	python3 verification/group_uvm.py $(@D)
	$(MAKE) -C $(@D) -f Vcpu25_uvm_top.mk -j1 OPT_FAST=-O0 OPT_SLOW=-O0
uvm: obj_dir/uvm/sim
	$< +verilator+coverage+file+obj_dir/uvm.dat
UNIT := $(strip $(file <unit.f))
obj_dir/n%/sim: $(UNIT) tb/cpu21_history.sv tb/cpu25_tb.sv tb/dram.svh tb/scenarios.svh tb/package.svh
	mkdir -p $(@D)
	$(BUILD) $(filter %.sv,$^) --top-module cpu25_tb -GT=$(word 1,$(subst -, ,$*)) -GHASH=$(word 2,$(subst -, ,$*)) -GBROADCAST=$(word 3,$(subst -, ,$*)) --Mdir $(@D) -o sim
.DEFAULT_GOAL := test
.NOTPARALLEL:
.PHONY: test lint wave1 wave2 wave3 uvm inherit rtl-mutation formal kernel guest scale migrate report regress g001
SEED ?= 25
export VERILATOR JOBS
test: obj_dir/n8-0-0/sim
	$< +SEED=$(SEED)
lint:
	$(VERILATOR) --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -DSYNTHESIS -f unit.f --top-module cpu25_numa
	@set -e; for n in device telemetry; do $(VERILATOR) --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -DSYNTHESIS -f unit.f rtl/cpu25_$$n.sv --top-module cpu25_$$n; done
wave1: lint link recovery cdc package device test obj_dir/n8-1-0/sim obj_dir/n8-0-1/sim
	obj_dir/n8-1-0/sim +SEED=$(SEED)
	obj_dir/n8-0-1/sim +SEED=$(SEED)
wave2: wave1 pressure obj_dir/n64-0-0/sim obj_dir/n64-1-0/sim inherit uvm formal rtl-mutation
	obj_dir/n64-0-0/sim +SEED=$(SEED)
	obj_dir/n64-1-0/sim +SEED=$(SEED)
formal:
	python3 verification/formal/crossing.py
	python3 verification/formal/structure.py
	python3 verification/formal/check.py
	python3 verification/formal/replay_sat.py
	python3 verification/compare_link.py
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
g001: regress
regress: wave2 wave3
report:
	python3 verification/report.py
.PHONY: litmus images
obj_dir/litmus/sim: $(FULL) tb/cpu21_history.sv tb/cpu25_litmus_tb.sv tb/dram.svh
	mkdir -p $(@D)
	$(BUILD) --hierarchical $(filter %.sv,$^) --top-module cpu25_litmus_tb --Mdir $(@D) -o sim
litmus: obj_dir/litmus/sim tb/litmus.hex
	$<
images:
	sh tb/assemble.sh
wave3: litmus images
.PHONY: replay
replay:
	GUEST_DIR="$(GUEST_DIR)" LINUX_TAR="$(LINUX_TAR)" python3 verification/replay.py

LINK := $(filter %_pkg.sv,$(UNIT)) rtl/cpu25_sideband_mgr.sv rtl/cpu25_d2d_link.sv tb/cpu25_link_tb.sv
obj_dir/link%/sim: $(LINK)
	mkdir -p $(@D)
	$(BUILD) $^ --top-module cpu25_link_tb -GW=$(word 1,$(subst -, ,$*)) -GWIDTH=$(word 2,$(subst -, ,$*)) -GLATENCY=$(word 3,$(subst -, ,$*)) -GDEPTH=$(word 4,$(subst -, ,$*)) --Mdir $(@D) -o sim
.PHONY: link package
link: obj_dir/link64-128-3-4/sim obj_dir/link192-64-5-8/sim obj_dir/link64-256-1-2/sim
	@set -e; for f in $^; do $$f; done
package: obj_dir/n8-0-0/sim
	$< +PACKAGE
	@set -e; for i in 0 1 2 3; do $< +FAIL=$$i; done
.PHONY: cdc
obj_dir/cdc/sim: rtl/cpu25_async_fifo.sv tb/cpu25_cdc_tb.sv
	mkdir -p $(@D)
	$(BUILD) --no-sched-zero-delay $^ --top-module cpu25_cdc_tb --Mdir $(@D) -o sim
cdc: obj_dir/cdc/sim
	@set -e; for pair in "2 7" "5 5" "7 3" "3 11"; do set -- $$pair; for n in 0 1; do $< +SRC=$$1 +DST=$$2 +ORDER=$$n; done; done
.PHONY: device
obj_dir/device/sim: $(UNIT) rtl/cpu25_device.sv rtl/cpu25_telemetry.sv tb/cpu21_history.sv tb/cpu25_device_tb.sv tb/dram.svh
	mkdir -p $(@D)
	$(BUILD) $(filter %.sv,$^) --top-module cpu25_device_tb --Mdir $(@D) -o sim
device: obj_dir/device/sim
	$<
.PHONY: pressure
obj_dir/p%/sim: $(UNIT) tb/cpu21_history.sv tb/cpu25_pressure_tb.sv tb/dram.svh
	mkdir -p $(@D)
	$(BUILD) $(filter %.sv,$^) --top-module cpu25_pressure_tb -GSLOW=$* --Mdir $(@D) -o sim
pressure: obj_dir/p0/sim obj_dir/p12/sim
	@set -e; for f in $^; do $$f; done
.PHONY: recovery
obj_dir/recovery/sim: $(filter-out tb/cpu25_link_tb.sv,$(LINK)) rtl/cpu25_telemetry.sv tb/cpu25_recovery_tb.sv
	mkdir -p $(@D)
	$(BUILD) $^ --top-module cpu25_recovery_tb --Mdir $(@D) -o sim
recovery: obj_dir/recovery/sim
	$<
