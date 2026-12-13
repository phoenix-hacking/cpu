VERILATOR ?= verilator
JOBS ?= 3
export MAKEFILES := $(strip $(MAKEFILES) $(abspath verification/hierarchy.mk))
RTL := $(strip $(file <sync/rtl.f))
TOP := cpu26_sync
FLAGS := --hierarchical --assert --timing --unroll-count 4 --replication-limit 16384
.PHONY: build lint
build: obj_dir/sync/sim
obj_dir/sync/sim: $(RTL) sync/tb/cpu21_history.sv sync/tb/$(TOP)_tb.sv sync/tb/dram.svh sync/tb/driver.svh sync/rtl.f sync/Makefile
	mkdir -p $(@D)
	# An unchanged generated top makefile can otherwise retrigger Verilator recursively.
	rm -f $(@D)/V$(TOP)_tb.mk
	$(VERILATOR) --binary $(FLAGS) -Wno-PINMISSING -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' --output-groups 48 --output-groups-size 4194304 --output-split-cfuncs 500 $(filter %.sv,$^) --top-module $(TOP)_tb --Mdir $(@D) -o sim
lint:
	mkdir -p obj_dir/sync-lint
	$(VERILATOR) --cc $(FLAGS) -DSYNTHESIS $(RTL) --top-module $(TOP) -GT=4 --Mdir obj_dir/sync-lint

.PHONY: kernels firmware
firmware:
	cd sync && bash kernel/assemble.sh
GUEST := $(if $(strip $(GUEST_DIR)),$(GUEST_DIR),obj_dir/guest/build)
ifeq ($(strip $(GUEST_DIR)),)
obj_dir/guest/build/cpu22.hex:
	bash sync/kernel/build.sh "$(LINUX_TAR)" obj_dir/guest
kernels: obj_dir/guest/build/cpu22.hex
endif
kernels: build firmware
	python3 sync/kernel/run.py "$(GUEST)" 7
	python3 sync/kernel/run.py "$(GUEST)" 0 --paired
	python3 sync/kernel/run.py "$(GUEST)" 0 --paired --retry
