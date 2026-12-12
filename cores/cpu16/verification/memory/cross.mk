# The vector interface carries element and field identity, visible here
# independently of the whole-host physical memory interface.
VERILATOR ?= verilator
JOBS ?= 2
DIR := obj_dir/memory-cross
.PHONY: cross
$(DIR)/sim: rtl.f $(strip $(file <rtl.f)) tb/cpu16_memory_cross_tb.sv verification/memory/cross.mk
	mkdir -p $(DIR)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) -f rtl.f tb/cpu16_memory_cross_tb.sv \
	  --top-module cpu16_memory_cross_tb --Mdir $(DIR) -o sim
cross: $(DIR)/sim
	@set -eu; ulimit -c 0; log=$(DIR)/seed-42.log; \
	  timeout 900 $< +SEED=42 >$$log 2>&1 || { tail -8 $$log; exit 1; }; \
	  grep '^CPU16_CROSS_PASS ' $$log
