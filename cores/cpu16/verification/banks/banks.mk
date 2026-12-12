VERILATOR ?= verilator
JOBS ?= 2
DIR := obj_dir/banks
.PHONY: banks
$(DIR)/sim: rtl.f $(strip $(file <rtl.f)) tb/cpu16_banks_tb.sv verification/banks/banks.mk
	mkdir -p $(DIR)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' \
	  --output-split-cfuncs 500 --output-groups 36 --output-groups-size 8388608 \
	  -f rtl.f tb/cpu16_banks_tb.sv --top-module cpu16_banks_tb --Mdir $(DIR) -o sim
banks: $(DIR)/sim
	@set -eu; ulimit -c 0; for seed in 1 42; do \
	  log=$(DIR)/seed-$$seed.log; \
	  timeout 900 $< +SEED=$$seed >$$log 2>&1 || { tail -12 $$log; exit 1; }; \
	  grep '^CPU16_BANKS_PASS ' $$log; done
