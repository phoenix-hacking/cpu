include sync/Makefile
# Use both processor specializations from the kernel build. The generated
# blocks have the same ports in the firmware-free barrier test.
BLOCKS := $(addprefix obj_dir/sync/Vcpu21_smp_processor_,e 2)
WRAPS := $(foreach d,$(BLOCKS),$(d)/$(patsubst V%,%,$(notdir $(d))).sv)
LIBS := $(foreach d,$(BLOCKS),$(abspath $(d)/lib$(patsubst V%,%,$(notdir $(d))).a))
.PHONY: handoff
handoff: obj_dir/handoff/sim
	$<
obj_dir/handoff/sim: obj_dir/sync/sim sync/tb/handoff.sv sync/handoff.mk
	mkdir -p $(@D)
	# Blocks were built by the prerequisite. Supply the empty rules include expected by Verilator.
	: > $(@D)/Vhandoff_hier.mk
	$(VERILATOR) --binary --timing --assert -Wno-PINMISSING --unroll-count 4 --replication-limit 16384 \
	  --hierarchical-block cpu21_smp_processor,cpu21_smp_processor_e \
	  --hierarchical-block "cpu21_smp_processor,cpu21_smp_processor_2,COMPACT,1'h1" \
	  -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' $(WRAPS) $(RTL) sync/tb/cpu21_history.sv \
	  sync/tb/handoff.sv $(LIBS) --top-module handoff --Mdir $(@D) -o sim
