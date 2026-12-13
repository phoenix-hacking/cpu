WINDOW := $(strip $(file <window.f))
SIMFLAGS = --binary --timing --assert --unroll-count 4 -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' --output-split-cfuncs 500
obj_dir/cases%/sim: $(WINDOW) tb/window_cases.sv
	mkdir -p $(@D)
	$(VERILATOR) $(SIMFLAGS) -DCPU27_NEGATIVE "-GH=1'b$*" $^ --top-module window_cases --Mdir $(@D) -o sim
obj_dir/sweep/sim: rtl/cpu23_pkg.sv $(WINDOW) rtl/cpu27_engine.sv tb/engine_sweep.sv
	mkdir -p $(@D)
	$(VERILATOR) $(SIMFLAGS) $^ --top-module engine_sweep --Mdir $(@D) -o sim
.PHONY: cases sweep
cases: obj_dir/cases0/sim obj_dir/cases1/sim
	python3 verification/directed.py
sweep: obj_dir/sweep/sim
	$<
