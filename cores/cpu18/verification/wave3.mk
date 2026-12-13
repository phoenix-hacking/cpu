VERILATOR ?= verilator
JOBS ?= 3
RTL := rtl.f $(strip $(file <rtl.f))
FLAGS := --binary --timing --assert -j $(JOBS) --unroll-count 4 -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' \
         --output-split-cfuncs 500 --output-groups 64 --output-groups-size 4194304
obj_dir/kernel/sim: $(RTL) verification/kernel/cpu18_kernel_tb.sv verification/wave3.mk
	mkdir -p $(@D)
	@# Discard obsolete generated hierarchy rules before rebuilding.
	rm -rf $(@D)/Vcpu18_*
	$(VERILATOR) $(FLAGS) --hierarchical -f rtl.f verification/kernel/cpu18_kernel_tb.sv --top-module cpu18_kernel_tb --Mdir $(@D) -o sim
obj_dir/protocol/sim: $(RTL) verification/wave3/cpu18_protocol_tb.sv verification/wave3.mk
	mkdir -p $(@D)
	$(VERILATOR) $(FLAGS) -f rtl.f verification/wave3/cpu18_protocol_tb.sv --top-module cpu18_protocol_tb --Mdir $(@D) -o sim
