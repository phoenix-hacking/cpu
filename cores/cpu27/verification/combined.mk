EXT := $(strip $(file <extension.f))
.PHONY: combined
combined: obj_dir/combined/sim
	$<
obj_dir/combined/sim: obj_dir/sync/sim tb/combined.sv tb/dram.svh $(EXT) verification/combined.mk
	mkdir -p $(@D)
	# Blocks were built by the prerequisite. Supply the empty rules include expected by Verilator.
	: > $(@D)/Vcombined_hier.mk
	$(VERILATOR) --binary --timing --assert -Wno-PINMISSING --unroll-count 4 --replication-limit 16384 \
	  --hierarchical-block cpu21_smp_processor,cpu21_smp_processor_e \
	  --hierarchical-block "cpu21_smp_processor,cpu21_smp_processor_2,COMPACT,1'h1" \
	  -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' $(WRAPS) $(RTL) $(EXT) tb/cpu21_history.sv \
	  tb/combined.sv $(LIBS) --top-module combined --Mdir $(@D) -o sim
