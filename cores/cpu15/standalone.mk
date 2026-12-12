include tops.mk
VERILATOR ?= $(if $(wildcard ../../.tools/python/verilator/bin/verilator),$(abspath ../../.tools/python/verilator/bin/verilator),verilator)
UVM_HOME ?= $(abspath ../../.tools/uvm)
UVM_SRC := $(abspath $(UVM_HOME))/src
WIDTH ?= 6
SEED ?= 1
SEEDS ?= $(SEED)
PROFILE ?= fast
TOP_fast = $(FAST_TOP)
TOP_fallback = cpu15_default_fallback_tb
TOP_uvm = $(UVM_TOP)
TOP_runahead-uvm = cpu15_ra_observer_top
PASS_fast = CPU15_SELECTIVE_EXECUTE_PASS
PASS_fallback = CPU15_IRQ_REPLAY_PASS
PASS_uvm = CPU15_POLICY_UVM_PASS
PASS_runahead-uvm = CPU15_RA_UVM_PASS
SIMDIR = obj_dir/$(PROFILE)-$(WIDTH)
IS_UVM = $(filter uvm runahead-uvm,$(PROFILE))
VFLAGS = --unroll-count 4 --assert -GWIDTH=$(WIDTH) -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -Wno-PINMISSING
UFLAGS = -Wno-lint -Wno-style -Wno-TIMESCALEMOD +define+UVM_NO_DPI +incdir+$(UVM_SRC) $(UVM_SRC)/uvm_pkg.sv
.PHONY: local-hardware local-lint local-fast local-fallback local-uvm local-runahead-uvm local-run local-regress
local-hardware local-lint:
	$(VERILATOR) --lint-only $(if $(filter local-hardware,$@),-DSYNTHESIS) $(VFLAGS) -f rtl.f --top-module $(RTL_TOP)
local-fast local-fallback local-uvm local-runahead-uvm:
	$(MAKE) local-run PROFILE=$(patsubst local-%,%,$@)
$(SIMDIR)/sim: $(PROFILE).f $(shell cat $(PROFILE).f) standalone.mk tops.mk
	mkdir -p $(SIMDIR)
	$(VERILATOR) --binary --timing --coverage-user $(VFLAGS) --output-split-cfuncs 500 --output-groups 48 --output-groups-size 8388608 \
		-j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' $(if $(IS_UVM),$(UFLAGS)) -f $(PROFILE).f --top-module $(TOP_$(PROFILE)) --Mdir $(SIMDIR) -o sim
local-run: $(SIMDIR)/sim
	@set -eu; ulimit -c 0; for n in $(SEEDS); do \
	  log=$(SIMDIR)/seed-$$n.log; \
	  timeout 180 $< +SEED=$$n +verilator+coverage+file+$(SIMDIR)/seed-$$n.dat >$$log 2>&1 || { tail -40 $$log; exit 1; }; \
	  grep -F '$(PASS_$(PROFILE))' $$log; \
	  if test -n '$(IS_UVM)'; then grep -E '^UVM_ERROR[[:space:]]*:[[:space:]]*0$$' $$log; grep -E '^UVM_FATAL[[:space:]]*:[[:space:]]*0$$' $$log; fi; \
	done
local-regress:
	@set -e; for w in 6 4; do for t in hardware fast fallback uvm runahead-uvm; do $(MAKE) local-$$t WIDTH=$$w SEEDS='1 42'; done; done
