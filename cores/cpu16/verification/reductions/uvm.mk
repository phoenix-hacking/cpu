VERILATOR ?= verilator
UVM_HOME ?= $(abspath ../../.tools/uvm)
JOBS ?= 2
DIR := obj_dir/fold-uvm
SRC := verification/reductions/cpu16_fold_uvm.sv
.PHONY: folds-uvm
$(DIR)/sim: uvm.f $(strip $(file <uvm.f)) $(SRC) verification/reductions/uvm.mk
	mkdir -p $(DIR)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' \
	  --output-groups 16 --output-groups-size 8388608 --coverage-user \
	  -Wno-lint -Wno-style -Wno-TIMESCALEMOD +define+UVM_NO_DPI +incdir+$(UVM_HOME)/src \
	  $(UVM_HOME)/src/uvm_pkg.sv -f uvm.f $(SRC) --top-module cpu16_fold_uvm_top --Mdir $(DIR) -o sim
folds-uvm: $(DIR)/sim
	@set -eu; ulimit -c 0; for seed in 1 42; do \
	  log=$(DIR)/seed-$$seed.log; \
	  timeout 480 $< +SEED=$$seed +verilator+coverage+file+$(DIR)/seed-$$seed.dat >$$log 2>&1 || { tail -15 $$log; exit 1; }; \
	  grep '^CPU16_FOLD_UVM_PASS ' $$log; done
