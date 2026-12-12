VERILATOR ?= verilator
JOBS ?= 2
DIR := obj_dir/pressure
.PHONY: pressure
$(DIR)/sim: ooo.f $(strip $(file <ooo.f)) tb/cpu16_pressure_tb.sv verification/memory/pressure.mk
	mkdir -p $(DIR)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' \
	  --unroll-count 4 -Wno-PINMISSING \
	  --output-split-cfuncs 500 --output-groups 90 --output-groups-size 8388608 \
	  -f ooo.f tb/cpu16_pressure_tb.sv --top-module cpu16_pressure_tb --Mdir $(DIR) -o sim
pressure: $(DIR)/sim
	@set -eu; ulimit -c 0; for seed in 1 42; do \
	  log=$(DIR)/seed-$$seed.log; \
	  timeout 900 $< +SEED=$$seed >$$log 2>&1 || { tail -12 $$log; exit 1; }; \
	  grep '^CPU16_PRESSURE_PASS ' $$log; done
