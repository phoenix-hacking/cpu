# Invoke from the CPU16 directory.
VERILATOR ?= verilator
JOBS ?= 2
WIDTH ?= 4
SEEDS ?= 1 42
WARM := obj_dir/warm-$(WIDTH)
COLD := obj_dir/reset
OPTS := --binary --timing --assert -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0'
.PHONY: warm cold
$(WARM)/sim: ooo.f $(strip $(file <ooo.f)) tb/cpu16_warm_tb.sv verification/reset/tests.mk
	mkdir -p $(WARM)
	$(VERILATOR) $(OPTS) --unroll-count 4 -GWIDTH=$(WIDTH) -Wno-PINMISSING \
	  --output-split-cfuncs 500 --output-groups 48 --output-groups-size 8388608 \
	  -f ooo.f tb/cpu16_warm_tb.sv --top-module cpu16_warm_tb --Mdir $(WARM) -o sim
warm: $(WARM)/sim
	@set -eu; ulimit -c 0; for s in $(SEEDS); do \
	  log=$(WARM)/seed-$$s.log; \
	  timeout 180 $< +SEED=$$s >$$log 2>&1 || { tail -10 $$log; exit 1; }; \
	  grep '^CPU16_WARM_PASS ' $$log; done
$(COLD)/sim: rtl.f $(strip $(file <rtl.f)) tb/cpu16_reset_tb.sv verification/reset/tests.mk
	mkdir -p $(COLD)
	$(VERILATOR) $(OPTS) -f rtl.f tb/cpu16_reset_tb.sv --top-module cpu16_reset_tb --Mdir $(COLD) -o sim
cold: $(COLD)/sim
	@set -eu; ulimit -c 0; log=$(COLD)/reset.log; \
	  timeout 60 $< >$$log 2>&1 || { tail -10 $$log; exit 1; }; grep '^CPU16_RESET_PASS ' $$log
