VERILATOR ?= verilator
UVM_HOME ?= $(abspath ../../.tools/uvm)
JOBS ?= 4
SEED ?= 19
export MAKEFILES := $(strip $(MAKEFILES) $(abspath verification/hierarchy.mk))
BUILD := --binary --timing --assert -j $(JOBS) --unroll-count 4 -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' \
         --output-groups 40 --output-groups-size 4194304 --output-split-cfuncs 500
.DEFAULT_GOAL := test
.PHONY: lint test system uvm unit-test wave1 wave2 check regress
lint:
	$(VERILATOR) --lint-only --assert -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM --unroll-count 4 -f rtl.f --top-module cpu19_core
test: obj_dir/fast/sim
	$< +SEED=$(SEED) +MODE=0
unit-test: obj_dir/unit/sim
	$<
uvm: obj_dir/uvm/sim
	$< +verilator+coverage+file+obj_dir/uvm/mesh.dat
system: obj_dir/system/sim
	$< +SEED=$(SEED)
obj_dir/fast/sim: fast.f $(strip $(file <fast.f)) Makefile verification/hierarchy.mk
	mkdir -p $(@D)
	rm -rf $(@D)/Vcpu19_*
	$(VERILATOR) $(BUILD) -f fast.f --top-module cpu19_tb --Mdir $(@D) -o sim
obj_dir/unit/sim: unit.f $(strip $(file <unit.f)) Makefile
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) -f unit.f --top-module cpu19_unit_tb --Mdir $(@D) -o sim
obj_dir/system/sim: system.f $(strip $(file <system.f)) Makefile verification/hierarchy.mk
	mkdir -p $(@D)
	rm -rf $(@D)/Vcpu19_*
	$(VERILATOR) $(BUILD) --hierarchical -f system.f --top-module cpu19_system_tb --Mdir $(@D) -o sim
obj_dir/uvm/sim: uvm.f $(strip $(file <uvm.f)) Makefile verification/hierarchy.mk $(UVM_HOME)/src/uvm_pkg.sv
	mkdir -p $(@D)
	rm -rf $(@D)/Vcpu19_*
	$(VERILATOR) $(subst OPT_FAST=-O1,OPT_FAST=-O0,$(BUILD)) --coverage-user -Wno-lint -Wno-style -Wno-TIMESCALEMOD \
	  +define+UVM_NO_DPI +incdir+$(UVM_HOME)/src $(UVM_HOME)/src/uvm_pkg.sv \
	  -f uvm.f --top-module cpu19_uvm_top --Mdir $(@D) -o sim
wave1: lint obj_dir/fast/sim obj_dir/unit/sim obj_dir/uvm/sim
	python3 verification/run.py wave1 --verilator "$(VERILATOR)" --jobs $(JOBS)
wave2: lint obj_dir/fast/sim obj_dir/unit/sim obj_dir/uvm/sim obj_dir/system/sim
	python3 verification/run.py wave2 --verilator "$(VERILATOR)" --jobs $(JOBS)
regress: wave3
check:
	python3 verification/run.py check
	python3 verification/test_archive.py
	python3 verification/wave3/run3.py check
	python3 verification/wave3/test_record.py
.PHONY: rtl-mutation
rtl-mutation: obj_dir/unit/sim
	python3 verification/run.py mutate --verilator "$(VERILATOR)" --jobs $(JOBS)

.PHONY: wave3 wave3-binaries kernel-sweep retrain-proof
wave3-binaries:
	$(MAKE) -f verification/wave3.mk obj_dir/pressure/sim obj_dir/restart/sim obj_dir/inherited/sim
wave3: wave2 wave3-binaries
	python3 verification/wave3/run3.py run --verilator "$(VERILATOR)"
retrain-proof:
	mkdir -p obj_dir
	python3 verification/wave3/prove.py
kernel-sweep:
	@test -f "$(LINUX_TAR)" || { echo 'Supply LINUX_TAR=/path/linux-6.12.60.tar.xz' >&2; exit 2; }
	$(MAKE) -f verification/wave3.mk obj_dir/kernel/sim
	@set -eu; work=$$(mktemp -d obj_dir/linux.XXXXXXXX); trap 'rm -rf "$$work"' EXIT; \
	  JOBS=$(JOBS) bash verification/kernel/build.sh "$(LINUX_TAR)" "$$work"; \
	  python3 verification/wave3/run3.py kernel --verilator "$(VERILATOR)" --guest "$$work/build"
