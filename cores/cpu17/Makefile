VERILATOR ?= verilator
UVM_HOME ?= $(abspath ../../.tools/uvm)
JOBS ?= 2
SEED ?= 17
RTL := rtl.f $(strip $(file <rtl.f))
FLAGS := -Wno-PINMISSING --unroll-count 4
BUILD := --binary --timing --assert -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' \
  --output-split-cfuncs 500 --output-groups 64 --output-groups-size 4194304
PROGRAM := obj_dir/program/sim

.PHONY: test lint
test: $(PROGRAM)
	$(PROGRAM) +SEED=$(SEED) +BLOCK=0
	$(PROGRAM) +SEED=$(SEED) +BLOCK=1
	$(PROGRAM) +SEED=$(SEED) +BLOCK=0 +SOLO
	$(PROGRAM) +SEED=5 +HOT
	$(PROGRAM) +SEED=17 +HOT +REQUIRE_COISSUE

lint:
	$(VERILATOR) --lint-only $(FLAGS) --assert -f rtl.f --top-module cpu17_core
	$(VERILATOR) --lint-only $(FLAGS) -DSYNTHESIS -f rtl.f --top-module cpu17_core

$(PROGRAM): $(RTL) tb/cpu17_reset.svh fast.f tb/cpu17_program_tb.sv Makefile
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) $(FLAGS) -f fast.f --top-module cpu17_program_tb --Mdir $(@D) -o sim

PAIR := obj_dir/pair/sim
.PHONY: unit-test
unit-test: $(PAIR)
	$(PAIR) +SEED=$(SEED)
$(PAIR): $(RTL) tb/cpu17_tb.sv Makefile
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) $(FLAGS) -f rtl.f tb/cpu17_tb.sv --top-module cpu17_tb --Mdir $(@D) -o sim

UVM := obj_dir/uvm/sim
UVMSRC := verification/uvm/cpu17_uvm_top.sv
.PHONY: uvm
uvm: $(UVM)
	$(UVM) +SEED=$(SEED) +verilator+coverage+file+obj_dir/uvm/identity.dat
$(UVM): $(RTL) uvm.f tb/cpu17_tb.sv $(UVMSRC) Makefile $(UVM_HOME)/src/uvm_pkg.sv
	mkdir -p $(@D)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' \
	  --output-groups 24 --output-groups-size 8388608 --coverage-user \
	  -Wno-lint -Wno-style -Wno-TIMESCALEMOD +define+UVM_NO_DPI +incdir+$(UVM_HOME)/src \
	  $(UVM_HOME)/src/uvm_pkg.sv -f uvm.f --top-module cpu17_uvm_top --Mdir $(@D) -o sim

SERVICE := obj_dir/service/sim
.PHONY: service
service: $(SERVICE)
	$(SERVICE) +SEED=$(SEED)
$(SERVICE): $(RTL) tb/cpu17_service_tb.sv Makefile
	mkdir -p $(@D)
	$(VERILATOR) --binary --timing --assert -j $(JOBS) $(FLAGS) -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' \
	  -f rtl.f tb/cpu17_service_tb.sv --top-module cpu17_service_tb --Mdir $(@D) -o sim

.PHONY: regress check wave1 rtl-mutation binaries
binaries: $(PROGRAM) $(PAIR) $(SERVICE) $(UVM)
regress wave1: lint binaries
	python3 verification/run.py run --verilator "$(VERILATOR)" --jobs $(JOBS)
rtl-mutation: $(SERVICE)
	python3 verification/run.py mutate --verilator "$(VERILATOR)" --jobs $(JOBS)
check:
	python3 verification/run.py validate

CONTROL := obj_dir/control/sim
POOL := obj_dir/pool/sim
VECTOR := obj_dir/vector/sim
.PHONY: control pool vector wave2
binaries: $(CONTROL) $(POOL) $(VECTOR)
wave2: regress
control: $(CONTROL)
	$(CONTROL) +SEED=$(SEED)
	$(CONTROL) +SEED=$(SEED) +SWITCH
pool: $(POOL)
	$(POOL) +SEED=$(SEED)
vector: $(VECTOR)
	$(VECTOR) +SEED=$(SEED)
$(CONTROL): $(RTL) tb/cpu17_control_tb.sv tb/cpu17_switch.svh Makefile
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) $(FLAGS) -f rtl.f tb/cpu17_control_tb.sv --top-module cpu17_control_tb --Mdir $(@D) -o sim
$(POOL): $(RTL) tb/cpu17_pool_tb.sv Makefile
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) $(FLAGS) -f rtl.f tb/cpu17_pool_tb.sv --top-module cpu17_pool_tb --Mdir $(@D) -o sim
$(VECTOR): $(RTL) tb/cpu17_vector_tb.sv Makefile
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) $(FLAGS) -f rtl.f tb/cpu17_vector_tb.sv --top-module cpu17_vector_tb --Mdir $(@D) -o sim

SYSTEM := obj_dir/system/sim
$(SYSTEM): $(RTL) tb/cpu17_system_tb.sv Makefile
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) $(FLAGS) -f rtl.f tb/cpu17_system_tb.sv --top-module cpu17_system_tb --Mdir $(@D) -o sim

PRESSURE := obj_dir/pressure/sim
$(PRESSURE): $(RTL) tb/cpu17_pressure_tb.sv Makefile
	mkdir -p $(@D)
	$(VERILATOR) $(BUILD) $(FLAGS) -f rtl.f tb/cpu17_pressure_tb.sv --top-module cpu17_pressure_tb --Mdir $(@D) -o sim

.PHONY: wave3 communication pressure workloads
binaries: $(SYSTEM) $(PRESSURE)
wave3: regress
communication: $(SYSTEM) $(PRESSURE)
	python3 verification/wave3.py communication --jobs $(JOBS)
pressure: $(SYSTEM) $(PRESSURE)
	python3 verification/wave3.py pressure --jobs $(JOBS)
workloads: $(SYSTEM)
	python3 verification/wave3.py workloads --jobs $(JOBS)
