UVM_HOME ?= $(abspath ../../.tools/uvm)
UVM_JOBS ?= 2
obj_dir/uvm/sim: $(strip $(file <window.f)) tb/cpu27_uvm_top.sv $(UVM_HOME)/src/uvm_pkg.sv verification/group_uvm.py
	mkdir -p $(@D)
	rm -f $(@D)/Vcpu27_uvm_top_classes.mk $(@D)/Vcpu27_uvm_top__verFiles.dat
	$(VERILATOR) --cc --unroll-count 4 --main --exe --timing --assert --output-split-cfuncs 500 \
	  --coverage-user -Wno-lint -Wno-style -Wno-TIMESCALEMOD -Wno-PINMISSING +define+UVM_NO_DPI \
	  +incdir+$(UVM_HOME)/src $(UVM_HOME)/src/uvm_pkg.sv -f window.f tb/cpu27_uvm_top.sv \
	  --top-module cpu27_uvm_top --Mdir $(@D) -o sim
	python3 verification/group_uvm.py $(@D)
	# Both C++ groups use identical flags. Share the large precompiled header.
	$(MAKE) -C $(@D) -f Vcpu27_uvm_top.mk -j1 OPT_FAST=-O0 OPT_SLOW=-O0 Vcpu27_uvm_top__pch.h.fast.gch
	ln -f $(@D)/Vcpu27_uvm_top__pch.h.fast.gch $(@D)/Vcpu27_uvm_top__pch.h.slow.gch
	$(MAKE) -C $(@D) -f Vcpu27_uvm_top.mk -j$(UVM_JOBS) OPT_FAST=-O0 OPT_SLOW=-O0
uvm: obj_dir/uvm/sim
	$< +verilator+coverage+file+obj_dir/uvm.dat
