.DEFAULT_GOAL := test
include tops.mk
VERILATOR ?= $(if $(wildcard ../../.tools/python/verilator/bin/verilator),$(abspath ../../.tools/python/verilator/bin/verilator),verilator)
UVM_HOME ?= $(abspath ../../.tools/uvm)
UVM_SRC := $(abspath $(UVM_HOME))/src
JOBS ?= 2
VLEN ?= 256
LANES ?= 2
WRITE_BANKS ?= 2
SEED ?= 1
SEEDS ?= $(SEED)
UVM_TIMEOUT ?= 600
OPTS := -GVLEN=$(VLEN) -GLANES=$(LANES)
BUILD := obj_dir/$(VLEN)-$(LANES)$(if $(filter-out 2,$(WRITE_BANKS)),-b$(WRITE_BANKS))
ENGINE := $(OPTS) -GWRITE_BANKS=$(WRITE_BANKS)
FLAGS := --binary --timing --assert $(ENGINE) -j $(JOBS) -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC \
	--output-groups 16 --output-groups-size 8388608 -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0'
.PHONY: local-fast local-lint local-hardware local-uvm lint test uvm regress
local-fast: test
local-lint: lint
local-uvm: uvm
lint local-hardware:
	$(VERILATOR) --lint-only --assert -Wall $(ENGINE) $(if $(filter local-hardware,$@),-DSYNTHESIS) --top-module $(RTL_TOP) -f rtl.f
$(BUILD)/fast/sim: fast.f $(strip $(file <fast.f)) Makefile tops.mk
	mkdir -p $(BUILD)/fast
	$(VERILATOR) $(FLAGS) --top-module $(FAST_TOP) -f fast.f --Mdir $(BUILD)/fast -o sim
test: lint $(BUILD)/fast/sim
	@set -eu; ulimit -c 0; for s in $(SEEDS); do \
	  log=$(BUILD)/fast/seed-$$s.log; \
	  timeout 120 $(BUILD)/fast/sim +SEED=$$s >$$log 2>&1 || { tail -20 $$log; exit 1; }; \
	  grep '^CPU16_CHECKED ' $$log; grep '^CPU16_PASS ' $$log; done
$(BUILD)/uvm/sim: uvm.f $(strip $(file <uvm.f)) Makefile tops.mk
	mkdir -p $(BUILD)/uvm
	$(VERILATOR) $(FLAGS) --coverage-user -Wno-lint -Wno-style -Wno-TIMESCALEMOD \
	  +define+UVM_NO_DPI +incdir+$(UVM_SRC) $(UVM_SRC)/uvm_pkg.sv \
	  --top-module $(UVM_TOP) -f uvm.f --Mdir $(BUILD)/uvm -o sim
uvm: lint $(BUILD)/uvm/sim
	@set -eu; ulimit -c 0; for s in $(SEEDS); do \
	  log=$(BUILD)/uvm/seed-$$s.log; \
	  timeout $(UVM_TIMEOUT) $(BUILD)/uvm/sim +SEED=$$s +verilator+coverage+file+$(BUILD)/uvm/seed-$$s.dat >$$log 2>&1 || { tail -20 $$log; exit 1; }; \
	  grep '^CPU16_CHECKED ' $$log; grep 'CPU16_UVM_PASS' $$log; \
	  grep -E '^UVM_ERROR[[:space:]]*:[[:space:]]*0$$' $$log; \
	  grep -E '^UVM_FATAL[[:space:]]*:[[:space:]]*0$$' $$log; done
include verification.mk
