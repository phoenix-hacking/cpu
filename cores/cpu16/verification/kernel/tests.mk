VERILATOR ?= verilator
JOBS ?= 2
WIDTH ?= 4
DIR := obj_dir/kernel-$(WIDTH)
TOP := cpu16_kernel_tb
BUILD := verification/kernel/tests.mk
.PHONY: build checker
build: $(DIR)/sim
$(DIR)/sim: ooo.f $(strip $(file <ooo.f)) tb/$(TOP).sv $(BUILD)
	mkdir -p $(DIR)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' \
	  --unroll-count 4 -GWIDTH=$(WIDTH) -Wno-PINMISSING --output-split-cfuncs 500 \
	  --output-groups 64 --output-groups-size 4194304 -f ooo.f tb/$(TOP).sv \
	  --top-module $(TOP) --Mdir $(DIR) -o sim
checker: obj_dir/kernel-check/sim
obj_dir/kernel-check/sim: tb/cpu16_kernel_check.sv $(BUILD)
	mkdir -p obj_dir/kernel-check
	$(VERILATOR) --binary --timing --assert --coverage-user -j $(JOBS) $< --top-module cpu16_kernel_check \
	  --Mdir obj_dir/kernel-check -o sim
