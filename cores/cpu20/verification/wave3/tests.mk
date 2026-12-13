VERILATOR ?= verilator
JOBS ?= 2
W := verification/wave3
K := $(W)/kernel
BUILD := --binary --timing --assert -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' --unroll-count 4 --output-split-cfuncs 500 --output-groups 48 --output-groups-size 4194304
FULL := $(filter-out tb/%,$(strip $(file <system.f)))
obj_dir/kernel/sim: $(FULL) $(K)/cpu20_kernel_tb.sv rtl/vm/cpu17_home.sv
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) -Wno-PINMISSING $(FULL) rtl/vm/cpu17_home.sv $(K)/cpu20_kernel_tb.sv --top-module cpu20_kernel_tb --Mdir $(@D) -o sim
obj_dir/reference/sim: $(K)/cpu17_reference.sv $(K)/differential.svh
	mkdir -p $(@D)
	$(VERILATOR) --binary --assert -j $(JOBS) -I$(K) $< --top-module cpu17_reference --Mdir $(@D) -o sim
VM_FILES := rtl/vm/cpu20_vm_pkg.sv rtl/vm/cpu20_l2_tlb.sv rtl/vm/cpu20_ptw_cluster.sv $(W)/cpu20_vm_tb.sv
obj_dir/vm/sim: $(VM_FILES)
	mkdir -p $(@D)
	$(VERILATOR) --binary --assert --timing -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' $^ --top-module cpu20_vm_tb --Mdir $(@D) -o sim
obj_dir/inherited/sim: $(FULL) $(W)/cpu20_inherited_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) -Wno-PINMISSING $^ --top-module cpu20_inherited_tb --Mdir $(@D) -o sim
obj_dir/helper/sim: $(strip $(file <rtl.f)) rtl/vm/cpu20_pointer.sv $(W)/cpu20_pointer_tb.sv
	mkdir -p $(@D)
	$(VERILATOR) --binary --assert --timing -j $(JOBS) $^ --top-module cpu20_pointer_tb --Mdir $(@D) -o sim

.PHONY: wave3 wave3-check kernel-sweep guest walk-mutation
wave3: obj_dir/kernel/sim obj_dir/remap/sim obj_dir/vm/sim obj_dir/helper/sim obj_dir/inherited/sim
	$(MAKE) obj_dir/system/sim VERILATOR='$(VERILATOR)' JOBS=$(JOBS)
	python3 $(W)/run3.py replay --verilator '$(VERILATOR)' --jobs $(JOBS)
wave3-check:
	python3 $(W)/run3.py check
walk-mutation:
	python3 $(W)/run3.py mutate --verilator '$(VERILATOR)' --jobs $(JOBS)
# Rebuild in a fresh directory or use a matching previously packed guest.
guest: obj_dir/kernel/sim obj_dir/reference/sim
	@if test -n "$(GUEST_DIR)"; then guest="$(GUEST_DIR)"; \
	else test -f "$(LINUX_TAR)" || { echo "Supply LINUX_TAR or GUEST_DIR" >&2; exit 2; }; \
	    out=$$(mktemp -d obj_dir/guest.XXXXXXXX); \
	    JOBS=$(JOBS) bash $(K)/build.sh "$(LINUX_TAR)" "$$out" || exit 1; guest="$$out/build"; fi; \
	python3 $(K)/boot.py "$$guest"
kernel-sweep: guest
	python3 $(W)/run3.py kernel-check
obj_dir/remap/sim: $(W)/cpu20_remap.sv
	mkdir -p $(@D)
	$(VERILATOR) --binary --assert -j $(JOBS) $< --top-module cpu20_remap --Mdir $(@D) -o sim
