VERILATOR ?= verilator
JOBS ?= 2
VLEN ?= 256
LANES := $(if $(filter 128,$(VLEN)),1,4)
BANKS := $(if $(filter 128,$(VLEN)),2,1)
DIR := obj_dir/folds-$(VLEN)
TOP := cpu16_reductions_tb
SOURCES := rtl/scalar/cpu05_fp_pkg.sv tb/$(TOP).sv
.PHONY: folds
$(DIR)/sim: rtl.f $(strip $(file <rtl.f)) $(SOURCES) verification/reductions/tests.mk
	mkdir -p $(DIR)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) -GVLEN=$(VLEN) -GLANES=$(LANES) \
	  -GWRITE_BANKS=$(BANKS) --output-groups 16 --output-split-cfuncs 500 \
	  -f rtl.f $(SOURCES) --top-module $(TOP) --Mdir $(DIR) -o sim
folds: $(DIR)/sim
	@set -eu; ulimit -c 0; log=$(DIR)/seed-42.log; \
	  timeout 900 $< +SEED=42 >$$log 2>&1 || { tail -12 $$log; exit 1; }; \
	  grep '^CPU16_FOLD_PASS ' $$log
