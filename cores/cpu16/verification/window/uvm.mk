include verification/window/tests.mk
UVM_HOME ?= $(abspath ../../.tools/uvm)
UVMDIR := obj_dir/window-uvm
UVMSRC := verification/window/cpu16_window_uvm.sv
.PHONY: window-uvm
window-uvm: $(UVMDIR)/sim
$(UVMDIR)/sim: rtl.f $(strip $(file <rtl.f)) $(RTL) $(TB) $(UVMSRC) verification/window/tests.mk verification/window/uvm.mk
	mkdir -p $(UVMDIR)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' \
	  --output-groups 16 --output-groups-size 8388608 --coverage-user \
	  -Wno-lint -Wno-style -Wno-TIMESCALEMOD +define+UVM_NO_DPI +incdir+$(UVM_HOME)/src \
	  $(UVM_HOME)/src/uvm_pkg.sv -f rtl.f $(RTL) $(TB) $(UVMSRC) \
	  --top-module cpu16_window_uvm_top --Mdir $(UVMDIR) -o sim
