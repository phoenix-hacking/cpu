# Run from cores/cpu16. Both programs execute on the full scalar/vector host.
VERILATOR ?= verilator
JOBS ?= 2
WIDTH ?= 4
TEST ?= restart
SEED ?= 42
DIR := obj_dir/program-$(TEST)-$(WIDTH)
TOP := cpu16_$(TEST)_tb
.PHONY: run build
build: $(DIR)/sim
$(DIR)/sim: ooo.f $(strip $(file <ooo.f)) tb/$(TOP).sv tb/cpu16_program.svh verification/programs/tests.mk
	mkdir -p $(DIR)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' \
	  --unroll-count 4 -GWIDTH=$(WIDTH) -Wno-PINMISSING \
	  --output-split-cfuncs 500 --output-groups 48 --output-groups-size 8388608 \
	  -f ooo.f tb/$(TOP).sv --top-module $(TOP) --Mdir $(DIR) -o sim
run: $(DIR)/sim
	@set -eu; ulimit -c 0; log=$(DIR)/seed-$(SEED).log; \
	  timeout 1200 $< +SEED=$(SEED) >$$log 2>&1 || { tail -10 $$log; exit 1; }; \
	  grep '^CPU16_.*_PASS ' $$log
