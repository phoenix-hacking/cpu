VERILATOR ?= verilator
JOBS ?= 2
export MAKEFILES := $(strip $(MAKEFILES) $(abspath verification/hierarchy.mk))
G := graduation
FAB := rtl/cpu20_net_pkg.sv rtl/cpu20_adapter.sv rtl/cpu20_switch.sv rtl/cpu20_link.sv rtl/cpu20_router.sv rtl/cpu20_node.sv $(G)/rtl/cpu20_fabric.sv $(G)/rtl/cpu20_retrain.sv
FULL := $(strip $(file <graduation/rtl.f))
BUILD := --binary --assert --timing -j $(JOBS) --unroll-count 4 -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' --output-groups 40 --output-groups-size 4194304 --output-split-cfuncs 500
obj_dir/platform/sim: $(FULL) $(G)/tb/cpu20_platform_tb.sv $(G)/tb/mixed.svh
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) --hierarchical $(filter %.sv,$^) --top-module cpu20_platform_tb --Mdir $(@D) -o sim
obj_dir/pressure/sim: $(FULL) $(G)/tb/cpu20_pressure_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) $^ --top-module cpu20_pressure_tb --Mdir $(@D) -o sim
obj_dir/restart/sim: $(FAB) $(G)/tb/cpu20_restart_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) $^ --top-module cpu20_restart_tb --Mdir $(@D) -o sim
obj_dir/load/sim: $(FULL) $(G)/tb/cpu20_load_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) --hierarchical $^ --top-module cpu20_load_tb --Mdir $(@D) -o sim

.DEFAULT_GOAL := check
.PHONY: check g001 mesh-kernel tag-mutation claim-test retrain-proof
check:
	python3 verification/test_archive.py
	python3 $(G)/verify.py check
retrain-proof:
	mkdir -p obj_dir
	python3 $(G)/tb/prove.py
claim-test:
	mkdir -p obj_dir
	python3 $(G)/claim.py --verilator '$(VERILATOR)' --jobs $(JOBS)
tag-mutation:
	mkdir -p obj_dir
	python3 $(G)/alias.py --verilator '$(VERILATOR)' --jobs $(JOBS)
g001: obj_dir/full_uvm/sim obj_dir/platform/sim obj_dir/pressure/sim obj_dir/restart/sim obj_dir/load/sim
	python3 $(G)/measure.py
	python3 $(G)/claim.py --verilator '$(VERILATOR)' --jobs $(JOBS)
	python3 $(G)/alias.py --verilator '$(VERILATOR)' --jobs $(JOBS)
	python3 $(G)/verify.py compare
mesh-kernel: obj_dir/platform/sim
	@set -eu; if test -n "$(GUEST_DIR)"; then guest="$(GUEST_DIR)"; \
	else test -f "$(LINUX_TAR)" || { echo "Supply LINUX_TAR or GUEST_DIR" >&2; exit 2; }; \
	    out=$$(mktemp -d obj_dir/meshguest.XXXXXXXX); trap 'rm -rf "$$out"' EXIT; \
	    JOBS=$(JOBS) bash $(G)/kernel/build.sh "$(LINUX_TAR)" "$$out"; guest="$$out/build"; fi; \
	python3 $(G)/guest.py "$$guest"
	python3 $(G)/verify.py kernel

UVM_HOME ?= $(abspath ../../.tools/uvm)
BANK_FILES := $(strip $(file <rtl.f)) rtl/cpu20_net_pkg.sv rtl/vm/cpu20_pointer.sv $(G)/rtl/cpu20_full_bank.sv
obj_dir/full_uvm/sim: $(BANK_FILES) $(G)/tb/cpu20_full_uvm.sv $(UVM_HOME)/src/uvm_pkg.sv $(G)/tests.mk
	mkdir -p $(@D)
	$(VERILATOR) --binary --timing --assert -j 1 -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' \
	  --output-groups 24 --output-groups-size 4194304 --output-split-cfuncs 500 \
	  --coverage-user -Wno-lint -Wno-style -Wno-TIMESCALEMOD +define+UVM_NO_DPI \
	  +incdir+$(UVM_HOME)/src $(UVM_HOME)/src/uvm_pkg.sv $(BANK_FILES) $(G)/tb/cpu20_full_uvm.sv \
	  --top-module cpu20_full_uvm --Mdir $(@D) -o sim
.PHONY: full-uvm
full-uvm: obj_dir/full_uvm/sim
	python3 $(G)/measure.py uvm
