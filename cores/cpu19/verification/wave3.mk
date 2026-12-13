include Makefile
RTL19 := $(filter rtl/%,$(file <system.f))
FAB19 := $(strip $(file <rtl.f)) rtl/cpu19_retrain.sv
OBJ19 := obj_dir
$(OBJ19)/kernel/sim: $(RTL19) verification/kernel/cpu19_kernel_tb.sv verification/wave3.mk
	mkdir -p $(@D)
	rm -rf $(@D)/Vcpu19_*
	$(VERILATOR) $(BUILD) --hierarchical $(RTL19) verification/kernel/cpu19_kernel_tb.sv --top-module cpu19_kernel_tb --Mdir $(@D) -o sim
$(OBJ19)/inherited/sim: $(RTL19) verification/wave3/cpu19_inherited_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) -Wno-PINMISSING $(RTL19) verification/wave3/cpu19_inherited_tb.sv --top-module cpu19_inherited_tb --Mdir $(@D) -o sim
$(OBJ19)/restart/sim: $(FAB19) verification/wave3/cpu19_restart_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) $^ --top-module cpu19_restart_tb --Mdir $(@D) -o sim
$(OBJ19)/pressure/sim: $(RTL19) verification/wave3/cpu19_pressure_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) $^ --top-module cpu19_pressure_tb --Mdir $(@D) -o sim
