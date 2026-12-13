VERILATOR ?= verilator
export MAKEFILES := $(strip $(MAKEFILES) $(abspath verification/wave3/hierarchy.mk))
UVM_HOME ?= $(abspath ../../.tools/uvm)
JOBS ?= 4
SEED ?= 18
RTL := rtl.f $(strip $(file <rtl.f))
COMMON := --binary --timing --assert -j $(JOBS) --unroll-count 4
BUILD := $(COMMON) -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' --output-split-cfuncs 500 \
         --output-groups 64 --output-groups-size 4194304
.DEFAULT_GOAL := test

.PHONY: system
system: obj_dir/system/sim
	$< +SEED=$(SEED)
obj_dir/system/sim: $(RTL) tb/cpu18_system_tb.sv Makefile
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) --hierarchical -f rtl.f tb/cpu18_system_tb.sv --top-module cpu18_system_tb --Mdir $(@D) -o sim

.PHONY: lint test uvm binaries wave1 wave2 regress check rtl-mutation
lint:
	$(VERILATOR) --lint-only --assert -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM --unroll-count 4 -f rtl.f --top-module cpu18_core
test: obj_dir/fast/sim
	$< +AGENTS=8 +SEED=$(SEED) +WAVE=2
uvm: obj_dir/uvm/sim
	$< +verilator+coverage+file+obj_dir/uvm/joins.dat
obj_dir/fast/sim: $(RTL) fast.f tb/cpu18_monitor.sv tb/cpu18_tb.sv Makefile
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) -f fast.f --top-module cpu18_tb --Mdir $(@D) -o sim
obj_dir/uvm/sim: $(RTL) uvm.f tb/cpu18_monitor.sv tb/cpu18_tb.sv verification/uvm/cpu18_uvm_top.sv $(UVM_HOME)/src/uvm_pkg.sv Makefile
	mkdir -p $(@D)
	$(VERILATOR) $(COMMON) --coverage-user -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' \
	  --output-groups 24 --output-groups-size 8388608 -Wno-lint -Wno-style -Wno-TIMESCALEMOD \
	  +define+UVM_NO_DPI +incdir+$(UVM_HOME)/src $(UVM_HOME)/src/uvm_pkg.sv \
	  -f uvm.f --top-module cpu18_uvm_top --Mdir $(@D) -o sim
binaries: obj_dir/fast/sim obj_dir/system/sim obj_dir/uvm/sim
wave1 wave2: lint binaries
	python3 verification/run.py $@ --verilator "$(VERILATOR)" --jobs $(JOBS)
regress: wave3
rtl-mutation: obj_dir/fast/sim
	python3 verification/run.py mutate --verilator "$(VERILATOR)" --jobs $(JOBS)
check:
	python3 verification/run.py check
	python3 verification/test_archive.py
	python3 verification/wave3/run3.py check
	python3 verification/wave3/test_record.py

.PHONY: wave3 kernel-sweep endpoint-proof wave3-binaries
wave3-binaries:
	$(MAKE) -f verification/wave3/arch.mk obj_dir/arch/sim obj_dir/protocol/sim
	$(MAKE) -f verification/wave3/inherited.mk obj_dir/inherited/sim
wave3: wave2 wave3-binaries
	python3 verification/wave3/run3.py run --verilator "$(VERILATOR)" --jobs $(JOBS)
endpoint-proof:
	mkdir -p obj_dir
	python3 verification/wave3/prove.py
kernel-sweep:
	@test -f "$(LINUX_TAR)" || { echo 'Provide LINUX_TAR=/path/linux-6.12.60.tar.xz' >&2; exit 2; }
	$(MAKE) -f verification/wave3.mk obj_dir/kernel/sim
	@set -eu; work=$$(mktemp -d obj_dir/guest.XXXXXXXX); trap 'rm -rf "$$work"' EXIT; \
	  JOBS=$(JOBS) bash verification/kernel/build.sh "$(LINUX_TAR)" "$$work"; \
	  python3 verification/wave3/run3.py kernel --verilator "$(VERILATOR)" --guest "$$work/build"
