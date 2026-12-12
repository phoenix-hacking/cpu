# Run from cores/cpu16. Each target builds the local RTL and an SV checker.
VERILATOR ?= verilator
JOBS ?= 2
WIDTH ?= 4
DIR := obj_dir/peer-$(WIDTH)
.PHONY: peer
$(DIR)/sim: ooo.f $(strip $(file <ooo.f)) tb/cpu16_peer_tb.sv verification/memory/tests.mk
	mkdir -p $(DIR)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' \
	  --unroll-count 4 -GWIDTH=$(WIDTH) -Wno-PINMISSING \
	  --output-split-cfuncs 500 --output-groups 48 --output-groups-size 8388608 \
	  -f ooo.f tb/cpu16_peer_tb.sv --top-module cpu16_peer_tb --Mdir $(DIR) -o sim
peer: $(DIR)/sim
	@set -eu; ulimit -c 0; log=$(DIR)/seed-42.log; \
	  timeout 1200 $< +SEED=42 >$$log 2>&1 || { tail -10 $$log; exit 1; }; \
	  grep '^CPU16_PEER_PASS ' $$log
