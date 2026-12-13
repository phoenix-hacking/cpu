.PHONY: scale
scale: obj_dir/scale/sim
	$<
	$< +MOVE +CORRECT
obj_dir/scale/sim: obj_dir/sync/sim tb/cpu27_tb.sv tb/driver.svh tb/dram.svh verification/scale.mk
	mkdir -p $(@D)
	# Blocks were built by the prerequisite. Supply the empty rules include expected by Verilator.
	: > $(@D)/Vcpu27_tb_hier.mk
	$(VERILATOR) --binary --timing --assert -Wno-PINMISSING --unroll-count 4 --replication-limit 16384 \
	  --hierarchical-block cpu21_smp_processor,cpu21_smp_processor_e \
	  --hierarchical-block "cpu21_smp_processor,cpu21_smp_processor_2,COMPACT,1'h1" \
	  --output-groups 48 --output-groups-size 4194304 --output-split-cfuncs 500 -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' $(WRAPS) $(RTL) tb/cpu21_history.sv \
	  tb/cpu27_tb.sv $(LIBS) --top-module cpu27_tb -GT=64 --Mdir $(@D) -o sim
