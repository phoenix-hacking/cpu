VERILATOR ?= verilator
JOBS ?= 4
export MAKEFILES := $(strip $(MAKEFILES) $(abspath verification/hierarchy.mk))
G := graduation
FULL := $(strip $(file <graduation/rtl.f))
BUILD := --binary --assert --timing -j $(JOBS) --unroll-count 4 -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' --output-groups 48 --output-groups-size 4194304 --output-split-cfuncs 500
obj_dir/g21/sim: $(FULL) tb/cpu21_history.sv $(G)/tb/cpu21_smp_platform_tb.sv $(G)/tb/mixed.svh $(G)/tb/dram.svh
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) --hierarchical $(filter %.sv,$^) --top-module cpu21_smp_platform_tb --Mdir $(@D) -o sim
FAB := $(addprefix $(G)/rtl/cpu21_smp_,$(addsuffix .sv,net_pkg adapter switch link router node fabric retrain))
VM := $(addprefix $(G)/rtl/cpu21_smp_,$(addsuffix .sv,vm_pkg l2_tlb ptw_cluster))
obj_dir/grestart/sim: $(FAB) $(G)/tb/cpu21_smp_restart_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) $^ --top-module cpu21_smp_restart_tb --Mdir $(@D) -o sim
obj_dir/gvm/sim: $(VM) $(G)/tb/cpu21_smp_vm_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) $^ --top-module cpu21_smp_vm_tb --Mdir $(@D) -o sim
obj_dir/ginherit/sim: $(FULL) $(G)/tb/cpu21_smp_inherited_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) -Wno-PINMISSING $^ --top-module cpu21_smp_inherited_tb --Mdir $(@D) -o sim
obj_dir/gpressure/sim: $(FULL) tb/cpu21_history.sv $(G)/tb/cpu21_smp_pressure_tb.sv $(G)/tb/dram.svh
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) $(filter %.sv,$^) --top-module cpu21_smp_pressure_tb --Mdir $(@D) -o sim
UVM_HOME ?= $(abspath ../../.tools/uvm)
BANK := $(strip $(file <rtl.f)) $(filter rtl/mesh/%,$(filter-out rtl/mesh/cpu21_mesh_arb.sv,$(FULL))) \
  $(G)/rtl/cpu21_smp_net_pkg.sv $(G)/rtl/cpu21_smp_pointer.sv $(G)/rtl/cpu21_smp_full_bank.sv
obj_dir/guvm/sim: $(BANK) tb/cpu21_history.sv $(G)/tb/cpu21_smp_full_uvm.sv $(UVM_HOME)/src/uvm_pkg.sv
	mkdir -p $(@D)
	$(VERILATOR) --binary --timing --assert -j 1 -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' \
	  --output-groups 24 --output-groups-size 4194304 --output-split-cfuncs 500 \
	  --coverage-user -Wno-lint -Wno-style -Wno-TIMESCALEMOD +define+UVM_NO_DPI \
	  +incdir+$(UVM_HOME)/src $(UVM_HOME)/src/uvm_pkg.sv $(BANK) tb/cpu21_history.sv $(G)/tb/cpu21_smp_full_uvm.sv \
	  --top-module cpu21_smp_full_uvm --Mdir $(@D) -o sim
obj_dir/gload/sim: $(FULL) tb/cpu21_history.sv $(G)/tb/cpu21_smp_load_tb.sv $(G)/tb/dram.svh
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) --hierarchical $(filter %.sv,$^) --top-module cpu21_smp_load_tb --Mdir $(@D) -o sim
obj_dir/gbank/sim: $(BANK) $(G)/tb/cpu21_bank_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) --top-module cpu21_bank_tb $^ --Mdir $(@D) -o sim
obj_dir/ghelper/sim: $(filter rtl/mesh/%,$(BANK)) rtl/mesh/cpu21_mesh_cache.sv $(G)/rtl/cpu21_smp_pointer.sv $(G)/tb/cpu21_smp_pointer_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) --top-module cpu21_smp_pointer_tb $^ --Mdir $(@D) -o sim
obj_dir/gclaim/sim: $(BANK) $(G)/tb/cpu21_smp_claim_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) --top-module cpu21_smp_claim_tb $^ --Mdir $(@D) -o sim

.DEFAULT_GOAL := check
.PHONY: check g001 mesh-kernel full-uvm bank-proof bank-mutation retrain-proof
check:
	@echo "Verifying pre-graduation snapshots. Their status predates G001."
	$(MAKE) check
	$(MAKE) -f verification/wave3/Makefile wave3-check
	python3 $(G)/verify.py check
bank-mutation:
	python3 $(G)/mutate.py '$(VERILATOR)'
bank-proof:
	python3 $(G)/bank_proof.py
	python3 $(G)/arb_proof.py
retrain-proof:
	mkdir -p obj_dir
	python3 $(G)/tb/prove.py
full-uvm: obj_dir/guvm/sim
	python3 $(G)/measure.py uvm
	python3 $(G)/verify.py uvm
g001: $(addprefix obj_dir/,$(addsuffix /sim,g21 grestart gvm ginherit gpressure guvm gload gbank gclaim ghelper gsc))
	python3 $(G)/measure.py fabric inherit uvm load mix
	python3 $(G)/mutate.py '$(VERILATOR)'
	python3 $(G)/verify.py compare
mesh-kernel: obj_dir/g21/sim
	@set -eu; guest="$(GUEST_DIR)"; \
	if [ -z "$$guest" ]; then \
	  test -f "$(LINUX_TAR)" || { echo "Supply GUEST_DIR or LINUX_TAR"; exit 2; }; \
	  out=$$(mktemp -d "$$(pwd)/obj_dir/guest32.XXXXXX"); \
	  JOBS=$(JOBS) bash $(G)/kernel/build.sh "$(LINUX_TAR)" "$$out"; guest="$$out/build"; fi; \
	python3 $(G)/measure.py guest "$$guest"
	python3 $(G)/verify.py kernel
obj_dir/gsc/sim: $(filter-out $(G)/rtl/cpu21_smp_platform.sv,$(FULL)) $(G)/tb/cpu21_smp_sc_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) --top-module cpu21_smp_sc_tb $^ --Mdir $(@D) -o sim
