include verification/wave3.mk
obj_dir/arch/sim: $(RTL) verification/wave3/cpu18_arch_tb.sv verification/wave3/arch.mk
	mkdir -p $(@D)
	@# Discard obsolete generated hierarchy rules before rebuilding.
	rm -rf $(@D)/Vcpu18_*
	$(VERILATOR) $(FLAGS) --hierarchical -f rtl.f verification/wave3/cpu18_arch_tb.sv --top-module cpu18_arch_tb --Mdir $(@D) -o sim
