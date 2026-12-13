VERILATOR ?= verilator
JOBS ?= 2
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
obj_dir/s%/sim: $(FULL) tb/cpu21_history.sv tb/cpu23_system_tb.sv tb/dram.svh
	mkdir -p $(@D)
	$(BUILD) --hierarchical $(filter %.sv,$^) -GT=$* --top-module cpu23_system_tb --Mdir $(@D) -o sim
kernel: obj_dir/s4/sim
	@set -e; for n in 0 7; do python3 kernel/run.py "$(GUEST_PATH)" $$n; done
.DEFAULT_GOAL := test
obj_dir/mmu%/sim: $(strip $(file <mmu.f)) tb/cpu23_mmu_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) --binary -j $(JOBS) --assert --timing $^ -GN=$* --top-module cpu23_mmu_tb --Mdir $(@D) -o sim
mmu: obj_dir/mmu8/sim obj_dir/mmu2/sim
	@set -e; for n in 2 8; do for s in 23 2718; do obj_dir/mmu$$n/sim +SEED=$$s; done; done
obj_dir/io/sim: $(strip $(file <io.f)) tb/cpu23_io_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) --binary -j $(JOBS) --assert --timing $^ --top-module cpu23_io_tb --Mdir $(@D) -o sim
io: obj_dir/io/sim
	@set -e; for s in 23 71 2718 8191; do $< +SEED=$$s; done
obj_dir/uvm/sim: $(strip $(file <uvm.f)) tb/dram.svh $(UVM_HOME)/src/uvm_pkg.sv verification/group_uvm.py
	mkdir -p $(@D)
	rm -f $(@D)/Vcpu23_uvm_top_classes.mk $(@D)/Vcpu23_uvm_top__verFiles.dat
	$(VERILATOR) --cc --main --exe --timing --assert --output-split-cfuncs 500 \
	  --coverage-user -Wno-lint -Wno-style -Wno-TIMESCALEMOD -Wno-PINMISSING +define+UVM_NO_DPI \
	  +incdir+$(UVM_HOME)/src $(UVM_HOME)/src/uvm_pkg.sv -f uvm.f \
	  --top-module cpu23_uvm_top --Mdir $(@D) -o sim
	python3 verification/group_uvm.py $(@D)
	$(MAKE) -C $(@D) -f Vcpu23_uvm_top.mk -j1 CXXFLAGS="-std=c++20" OPT_FAST=-O0 OPT_SLOW=-O0
uvm: obj_dir/uvm/sim
	$<
obj_dir/aia/sim: $(strip $(file <aia.f)) tb/cpu23_aia_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) --binary -j $(JOBS) --assert --timing $^ --top-module cpu23_aia_tb --Mdir $(@D) -o sim
aia: obj_dir/aia/sim
	$<
# Reuse the exact SMT block already built for the Linux regression.
BLOCK := obj_dir/s4/Vcpu21_smp_processor
obj_dir/bridge/sim: $(strip $(file <system.f)) tb/cpu23_device_tb.sv tb/cpu21_history.sv tb/dram.svh obj_dir/s4/sim
	mkdir -p $(@D)
	$(BUILD) -Wno-PINMISSING $(BLOCK)/cpu21_smp_processor.sv $(filter-out rtl/cpu21_smp_processor.sv,$(filter %.sv,$^)) $(abspath $(BLOCK)/libcpu21_smp_processor.a) --top-module cpu23_device_tb --Mdir $(@D) -o sim
device: obj_dir/bridge/sim
	$<
obj_dir/trap/sim: rtl/scalar/cpu05_pkg.sv rtl/cpu23_hypervisor_csr.sv tb/cpu23_trap_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) --binary -j 1 --assert --timing $^ --top-module cpu23_trap_tb --Mdir $(@D) -o sim
trap: obj_dir/trap/sim
	$<
