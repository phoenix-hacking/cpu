include verification/wave3.mk
obj_dir/inherited/sim: $(RTL) verification/wave3/cpu18_inherited_tb.sv verification/wave3/inherited.mk
	mkdir -p $(@D)
	$(VERILATOR) $(FLAGS) -Wno-PINMISSING -f rtl.f verification/wave3/cpu18_inherited_tb.sv --top-module cpu18_inherited_tb --Mdir $(@D) -o sim
