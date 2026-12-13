VERILATOR ?= verilator
JOBS ?= 3
UVM_HOME ?= $(abspath ../../.tools/uvm)
export MAKEFILES := $(strip $(MAKEFILES) $(abspath verification/hierarchy.mk))
BUILD = $(VERILATOR) --binary --assert --timing -j $(JOBS) --unroll-count 4 -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0' --output-groups 48 --output-groups-size 4194304 --output-split-cfuncs 500
# Release the elaborator before GCC builds the two flat processor benches.
FLAT_BUILD = $(subst --binary,--cc --main --exe,$(BUILD))
PROCESSOR_RTL := $(strip $(file <cpu.f))
VM := $(filter %_vm_pkg.sv %_l2_tlb.sv %_ptw_cluster.sv,$(PROCESSOR_RTL))
obj_dir/old/sim: $(PROCESSOR_RTL) tb/cpu21_smp_inherited_tb.sv tb/cpu26_pipeline.svh
	mkdir -p $(@D)
	$(FLAT_BUILD) -Wno-PINMISSING -Wno-BLKANDNBLK -Wno-MULTIDRIVEN $(filter %.sv,$^) --top-module cpu21_smp_inherited_tb --Mdir $(@D) -o sim
	$(MAKE) -C $(@D) -f Vcpu21_smp_inherited_tb.mk -j$(JOBS) OPT_FAST=-O1 OPT_SLOW=-O0
obj_dir/vm/sim: $(VM) tb/cpu21_smp_vm_tb.sv
	mkdir -p $(@D)
	$(BUILD) $^ --top-module cpu21_smp_vm_tb --Mdir $(@D) -o sim
inherit: obj_dir/old/sim obj_dir/vm/sim
	@set -e; for s in 1 42; do obj_dir/old/sim +SEED=$$s; done
	@set -e; for s in 22 71 2026; do obj_dir/vm/sim +SEED=$$s; done
FULL := $(strip $(file <rtl.f))
obj_dir/s%/sim: $(FULL) tb/cpu21_history.sv tb/cpu22_system_tb.sv tb/dram.svh
	mkdir -p $(@D)
	$(BUILD) --hierarchical $(filter %.sv,$^) -GT=$* --top-module cpu22_system_tb --Mdir $(@D) -o sim
kernel: obj_dir/s4/sim
	python3 kernel/run.py "$(GUEST_PATH)" 0
	python3 kernel/run.py "$(GUEST_PATH)" 7 --correct
scale: obj_dir/s64/sim
	$<
obj_dir/litmus/sim: $(FULL) tb/cpu21_history.sv tb/cpu22_litmus_tb.sv tb/dram.svh
	mkdir -p $(@D)
	$(BUILD) --hierarchical $(filter %.sv,$^) --top-module cpu22_litmus_tb --Mdir $(@D) -o sim
litmus: obj_dir/litmus/sim tb/litmus.hex
	$<
images:
	sh tb/assemble.sh
ifeq ($(strip $(GUEST_DIR)),)
GUEST_PATH := obj_dir/guest/build
$(GUEST_PATH)/cpu22.hex:
	$(MAKE) guest
kernel: $(GUEST_PATH)/cpu22.hex
else
GUEST_PATH := $(GUEST_DIR)
endif
.NOTPARALLEL:
obj_dir/uvm/sim: $(strip $(file <ras.f)) tb/cpu26_uvm_top.sv $(UVM_HOME)/src/uvm_pkg.sv verification/group_uvm.py
	mkdir -p $(@D)
	rm -f $(@D)/Vcpu26_uvm_top_classes.mk $(@D)/Vcpu26_uvm_top__verFiles.dat
	$(VERILATOR) --cc --main --exe --timing --assert --output-split-cfuncs 500 \
	  --coverage-user -Wno-lint -Wno-style -Wno-TIMESCALEMOD -Wno-PINMISSING +define+UVM_NO_DPI \
	  +incdir+$(UVM_HOME)/src $(UVM_HOME)/src/uvm_pkg.sv -f ras.f tb/cpu26_uvm_top.sv \
	  --top-module cpu26_uvm_top --Mdir $(@D) -o sim
	python3 verification/group_uvm.py $(@D)
	# Both C++ groups use identical flags. Share the large precompiled header.
	$(MAKE) -C $(@D) -f Vcpu26_uvm_top.mk -j1 OPT_FAST=-O0 OPT_SLOW=-O0 Vcpu26_uvm_top__pch.h.fast.gch
	ln -f $(@D)/Vcpu26_uvm_top__pch.h.fast.gch $(@D)/Vcpu26_uvm_top__pch.h.slow.gch
	$(MAKE) -C $(@D) -f Vcpu26_uvm_top.mk -j1 OPT_FAST=-O0 OPT_SLOW=-O0
uvm: obj_dir/uvm/sim
	$< +verilator+coverage+file+obj_dir/uvm.dat

RAS := $(strip $(file <ras.f))
FAST = $(VERILATOR) --binary --timing --assert -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O1 OPT_SLOW=-O0'
obj_dir/%/run: tb/cpu26_%_tb.sv $(RAS)
	mkdir -p $(@D)
	$(FAST) -f ras.f $< --top cpu26_$*_tb --Mdir $(@D) -o run
memory: obj_dir/memory/run
	$<
formal:
	python3 verification/formal/prove.py
CORE := $(strip $(file <platform.f))
obj_dir/s64/sim: $(CORE) tb/cpu21_history.sv tb/cpu22_system_tb.sv tb/dram.svh
	mkdir -p $(@D)
	$(BUILD) --hierarchical -DCPU26_PLATFORM $(filter %.sv,$^) -GT=64 --top-module cpu22_system_tb --Mdir $(@D) -o sim
migrate: obj_dir/s64/sim
	$< +MOVE +CORRECT
stop: obj_dir/s64/sim
	@set -e; for site in 1 2 3 4; do for cycle in 10 24 50; do $< +CHECK=$$site +AT=$$cycle; done; done
UNIT := $(strip $(file <unit.f))
obj_dir/directory/run: $(UNIT) rtl/cpu26_parity_wrap.sv tb/cpu26_directory_tb.sv tb/cpu26_directory_faults.svh
	mkdir -p $(@D)
	$(FAST) -Wno-BLKANDNBLK -Wno-MULTIDRIVEN $(filter %.sv,$^) --top cpu26_directory_tb --Mdir $(@D) -o run
directory: obj_dir/directory/run
	$<
obj_dir/n%/sim: $(UNIT) tb/cpu21_history.sv tb/cpu22_tb.sv tb/dram.svh tb/scenarios.svh
	mkdir -p $(@D)
	$(BUILD) $(filter %.sv,$^) --top-module cpu22_tb -GT=$(word 1,$(subst -, ,$*)) -GHASH=$(word 2,$(subst -, ,$*)) -GBROADCAST=$(word 3,$(subst -, ,$*)) --Mdir $(@D) -o sim
numa: obj_dir/n8-0-0/sim
	$< +SEED=26
obj_dir/service/run: tb/cpu26_tb.sv $(RAS)
	mkdir -p $(@D)
	$(FAST) -f ras.f $< --top cpu26_tb --Mdir $(@D) -o run
service: obj_dir/service/run
	$<
rtl-mutation: memory service
	python3 verification/mutations.py
pipeline: obj_dir/old/sim
	$< +STORAGE
CROSS_COMPILE ?= riscv64-linux-gnu-
software: obj_dir/service/run
	$(CROSS_COMPILE)gcc -march=rv64imac -mabi=lp64 -ffreestanding -Wall -Wextra -Werror -c firmware/ras.c -o obj_dir/ras.o
	$(CC) -std=c11 -Wall -Wextra -Werror firmware/ras.c firmware/replay.c -o obj_dir/edac
	$< > obj_dir/service.log
	obj_dir/edac < obj_dir/service.log

.DEFAULT_GOAL := test
.PHONY: test lint memory directory service software formal rtl-mutation pipeline inherit litmus uvm numa kernel images scale migrate stop wave1 wave2 wave3 report regress guest hardware-check records cost firmware
export VERILATOR JOBS
lint:
	$(VERILATOR) --lint-only -DSYNTHESIS -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -f unit.f --top-module cpu22_numa
	$(VERILATOR) --lint-only -DSYNTHESIS -Wall -Wno-UNUSEDSIGNAL -f ras.f --top-module cpu26_ras_ctrl
hardware-check: lint
	rm -rf obj_dir/hardware
	mkdir -p obj_dir/hardware
	$(VERILATOR) --cc --hierarchical --unroll-count 4 -DSYNTHESIS -f platform.f --top-module cpu26_core --Mdir obj_dir/hardware
test: memory directory service records
wave1: lint test formal software rtl-mutation cost
wave2: pipeline inherit numa images litmus uvm firmware
wave3: scale migrate stop kernel
regress: hardware-check wave1 wave2 wave3
report:
	python3 verification/report.py
guest:
	bash kernel/build.sh "$(LINUX_TAR)" obj_dir/guest
records: obj_dir/records/run
	$<
cost:
	python3 verification/cost.py
obj_dir/firmware.hex: firmware/entry.S firmware/poll.c firmware/ras.c firmware/ras.h firmware/firmware.ld
	mkdir -p obj_dir
	$(CROSS_COMPILE)gcc -march=rv64im_zicsr -mabi=lp64 -mcmodel=medany -Os -ffreestanding -nostdlib -static -fno-pic -fno-stack-protector -Wl,--no-relax,--build-id=none,-T,firmware/firmware.ld $(filter %.S %.c,$^) -o obj_dir/firmware.elf
	$(CROSS_COMPILE)objcopy -O binary obj_dir/firmware.elf obj_dir/firmware.bin
	od -An -v -tx8 --endian=little -w8 obj_dir/firmware.bin > $@
obj_dir/fw/sim: $(PROCESSOR_RTL) $(RAS) tb/cpu26_firmware_tb.sv
	mkdir -p $(@D)
	$(FLAT_BUILD) $^ --top-module cpu26_firmware_tb --Mdir $(@D) -o sim
	$(MAKE) -C $(@D) -f Vcpu26_firmware_tb.mk -j$(JOBS) OPT_FAST=-O1 OPT_SLOW=-O0
firmware: obj_dir/fw/sim obj_dir/firmware.hex
	$<
	$< +POISON
