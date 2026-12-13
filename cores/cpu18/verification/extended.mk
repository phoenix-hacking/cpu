VERILATOR ?= verilator
JOBS ?= 3
RTL := rtl.f $(strip $(file <rtl.f))
.PHONY: build
build: obj_dir/stress/sim obj_dir/wrap/sim
obj_dir/%/sim: $(RTL) tb/cpu18_%_tb.sv tb/cpu18_monitor.sv verification/extended.mk
	mkdir -p $(@D)
	$(VERILATOR) --binary --assert --timing -j $(JOBS) --unroll-count 4 -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' \
	   -f rtl.f tb/cpu18_monitor.sv tb/cpu18_$*_tb.sv --top-module cpu18_$*_tb --Mdir $(@D) -o sim
