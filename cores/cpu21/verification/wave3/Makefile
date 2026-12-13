VERILATOR ?= verilator
JOBS ?= 3
W := verification/wave3
export MAKEFILES := $(strip $(MAKEFILES) $(abspath verification/hierarchy.mk))
COMMON := --binary --assert --timing --unroll-count 4 -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' \
          --output-split-cfuncs 500 --output-groups 48 --output-groups-size 4194304
.DEFAULT_GOAL := wave3
obj_dir/boot/sim: $(W)/kernel.f $(strip $(file <$(W)/kernel.f))
	mkdir -p $(@D)
	$(VERILATOR) $(COMMON) -f $(W)/kernel.f --top-module cpu21_kernel_tb --Mdir $(@D) -o sim
obj_dir/mesh/sim: $(W)/mesh.f $(strip $(file <$(W)/mesh.f))
	mkdir -p $(@D)
	$(VERILATOR) $(COMMON) --hierarchical -f $(W)/mesh.f --top-module cpu21_mesh_tb --Mdir $(@D) -o sim
obj_dir/stress/sim: $(W)/stress.f $(strip $(file <$(W)/stress.f))
	mkdir -p $(@D)
	$(VERILATOR) --binary --assert --timing -j $(JOBS) -f $(W)/stress.f --top-module cpu21_stress_tb --Mdir $(@D) -o sim
obj_dir/policy/sim: $(W)/policy.f $(strip $(file <$(W)/policy.f))
	mkdir -p $(@D)
	$(VERILATOR) --binary --assert --timing -j $(JOBS) -f $(W)/policy.f --top-module cpu21_policy_tb --Mdir $(@D) -o sim
obj_dir/mix/sim: $(W)/mix.f $(strip $(file <$(W)/mix.f))
	mkdir -p $(@D)
	$(VERILATOR) --binary --assert --timing -j $(JOBS) -f $(W)/mix.f --top-module cpu21_mix_tb --Mdir $(@D) -o sim

GUEST ?= obj_dir/guest
.PHONY: wave3 wave3-check
wave3: obj_dir/stress/sim obj_dir/policy/sim obj_dir/mix/sim obj_dir/mesh/sim obj_dir/boot/sim
	python3 $(W)/run3.py run --guest "$(GUEST)" --verilator "$(VERILATOR)"
wave3-check:
	python3 $(W)/run3.py check
