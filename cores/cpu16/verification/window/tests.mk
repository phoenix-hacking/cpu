VERILATOR ?= verilator
JOBS ?= 2
LANES ?= 4
BANKS ?= 1
TOP := cpu16_window_tb
DIR := obj_dir/window-$(LANES)-$(BANKS)
RTL := rtl/scalar/cpu05_pkg.sv rtl/scalar/rv64_execute.sv rtl/cpu16_versions.sv rtl/cpu16_window.sv
TB := tb/$(TOP).sv
.PHONY: build lint
build: $(DIR)/sim
$(DIR)/sim: rtl.f $(strip $(file <rtl.f)) $(RTL) $(TB) verification/window/tests.mk
	mkdir -p $(DIR)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) -GLANES=$(LANES) -GBANKS=$(BANKS) \
	  --output-groups 10 --output-split-cfuncs 500 -f rtl.f $(RTL) $(TB) \
	  --top-module $(TOP) --Mdir $(DIR) -o sim
lint:
	$(VERILATOR) --lint-only --assert -Wall -Wno-UNUSEDPARAM -DSYNTHESIS -GLANES=$(LANES) -GBANKS=$(BANKS) \
	  -f rtl.f $(RTL) --top-module cpu16_window
