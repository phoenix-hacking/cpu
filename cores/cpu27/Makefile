VERILATOR ?= verilator
JOBS ?= 3
export MAKEFILES := $(strip $(MAKEFILES) $(abspath verification/hierarchy.mk))
RTL := $(strip $(file <rtl.f))
TOP := cpu27
FLAGS := --hierarchical --assert --timing --unroll-count 4 --replication-limit 16384
.PHONY: build lint
build: obj_dir/sync/sim
obj_dir/sync/sim: $(RTL) tb/cpu21_history.sv tb/$(TOP)_tb.sv tb/dram.svh tb/driver.svh rtl.f Makefile
	mkdir -p $(@D)
	# An unchanged generated top makefile can otherwise retrigger Verilator recursively.
	rm -f $(@D)/V$(TOP)_tb.mk
	$(VERILATOR) --binary $(FLAGS) -Wno-PINMISSING -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' --output-groups 48 --output-groups-size 4194304 --output-split-cfuncs 500 $(filter %.sv,$^) --top-module $(TOP)_tb --Mdir $(@D) -o sim
lint:
	mkdir -p obj_dir/sync-lint
	$(VERILATOR) --cc $(FLAGS) -DSYNTHESIS $(RTL) --top-module cpu27_core -GT=4 --Mdir obj_dir/sync-lint

.PHONY: kernels firmware
firmware:
	bash kernel/assemble.sh
GUEST := $(if $(strip $(GUEST_DIR)),$(GUEST_DIR),obj_dir/guest/build)
ifeq ($(strip $(GUEST_DIR)),)
obj_dir/guest/build/cpu22.hex:
	bash kernel/build.sh "$(LINUX_TAR)" obj_dir/guest
kernels: obj_dir/guest/build/cpu22.hex
endif
kernels: build firmware
	python3 kernel/run.py "$(GUEST)" 7 --vs --driver
	python3 kernel/run.py "$(GUEST)" 7
	python3 kernel/run.py "$(GUEST)" 0 --paired
	python3 kernel/run.py "$(GUEST)" 0 --paired --correct
# Use both processor specializations from the kernel build. The generated
# blocks have the same ports in the firmware-free barrier test.
BLOCKS := $(addprefix obj_dir/sync/Vcpu21_smp_processor_,e 2)
WRAPS := $(foreach d,$(BLOCKS),$(d)/$(patsubst V%,%,$(notdir $(d))).sv)
LIBS := $(foreach d,$(BLOCKS),$(abspath $(d)/lib$(patsubst V%,%,$(notdir $(d))).a))
.PHONY: handoff
handoff: obj_dir/handoff/sim
	$<
obj_dir/handoff/sim: obj_dir/sync/sim tb/handoff.sv tb/dram.svh Makefile
	mkdir -p $(@D)
	# Blocks were built by the prerequisite. Supply the empty rules include expected by Verilator.
	: > $(@D)/Vhandoff_hier.mk
	$(VERILATOR) --binary --timing --assert -Wno-PINMISSING --unroll-count 4 --replication-limit 16384 \
	  --hierarchical-block cpu21_smp_processor,cpu21_smp_processor_e \
	  --hierarchical-block "cpu21_smp_processor,cpu21_smp_processor_2,COMPACT,1'h1" \
	  -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' $(WRAPS) $(RTL) tb/cpu21_history.sv \
	  tb/handoff.sv $(LIBS) --top-module handoff --Mdir $(@D) -o sim
.PHONY: profiles
VM := $(filter %_vm_pkg.sv %_l2_tlb.sv %_ptw_cluster.sv,$(RTL))
obj_dir/sync_vm/sim: $(VM) tb/cpu21_smp_vm_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) --binary --timing --assert --unroll-count 4 -j $(JOBS) $^ --top-module cpu21_smp_vm_tb --Mdir $(@D) -o sim
profiles: obj_dir/profile_pair/sim obj_dir/sync_vm/sim
	@set -e; for s in 1 42; do obj_dir/profile_pair/sim +SEED=$$s; done
	@set -e; for s in 22 71 2026; do obj_dir/sync_vm/sim +SEED=$$s; done
obj_dir/profile_pair/sim: obj_dir/sync/sim tb/profile_pair.sv Makefile
	mkdir -p $(@D)
	# Blocks were built by the prerequisite. Supply the empty rules include expected by Verilator.
	: > $(@D)/Vprofile_pair_hier.mk
	$(VERILATOR) --binary --timing --assert -Wno-PINMISSING --unroll-count 4 --replication-limit 16384 \
	  --hierarchical-block cpu21_smp_processor,cpu21_smp_processor_e \
	  --hierarchical-block "cpu21_smp_processor,cpu21_smp_processor_2,COMPACT,1'h1" \
	  -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' $(WRAPS) $(RTL) \
	  tb/profile_pair.sv $(LIBS) --top-module profile_pair --Mdir $(@D) -o sim

include verification/cases.mk
include verification/uvm.mk
include verification/combined.mk
include verification/scale.mk
.PHONY: test uvm formal regress report
test: cases sweep
formal:
	python3 verification/prove.py
regress: test uvm formal combined handoff profiles scale kernels
report:
	python3 verification/report.py
