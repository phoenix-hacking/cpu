VERILATOR ?= verilator
JOBS ?= 2
DIR := obj_dir/kernel
TOP := cpu17_kernel_tb
BUILD := verification/kernel/tests.mk
.PHONY: build
build: $(DIR)/sim
$(DIR)/sim: rtl.f $(strip $(file <rtl.f)) tb/$(TOP).sv $(BUILD)
	mkdir -p $(DIR)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' \
	  --unroll-count 4 -Wno-PINMISSING --output-split-cfuncs 500 \
	  --output-groups 64 --output-groups-size 4194304 -f rtl.f tb/$(TOP).sv \
	  --top-module $(TOP) --Mdir $(DIR) -o sim

.PHONY: inherited
inherited: obj_dir/inherited/sim
obj_dir/inherited/sim: rtl.f $(strip $(file <rtl.f)) verification/kernel/cpu17_inherited_tb.sv $(BUILD)
	mkdir -p $(@D)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' \
	  --unroll-count 4 -Wno-PINMISSING --output-split-cfuncs 500 \
	  --output-groups 64 --output-groups-size 4194304 -f rtl.f verification/kernel/cpu17_inherited_tb.sv \
	  --top-module cpu17_inherited_tb --Mdir $(@D) -o sim

.PHONY: reference
reference: obj_dir/reference/sim
obj_dir/reference/sim: verification/kernel/cpu17_reference.sv verification/kernel/differential.svh $(BUILD)
	mkdir -p $(@D)
	$(VERILATOR) --binary --assert -j $(JOBS) -Iverification/kernel $< --top-module cpu17_reference --Mdir $(@D) -o sim
