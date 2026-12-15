SHELL := /bin/sh
.DEFAULT_GOAL := help
CPU ?= 1
SEED ?= 1
JOBS ?= $(if $(filter 14,$(CPU_NUMBER)),1,2)
MAX_DELAY ?= 7
CPU13_WORKERS ?= 2
UVM_WORKERS ?= 2
CPU_NUMBER := $(patsubst 0%,%,$(CPU))
CORE := cpu$(if $(filter 1 2 3 4 5 6 7 8 9,$(CPU_NUMBER)),0)$(CPU_NUMBER)
BUILD := build$(if $(filter-out cpu01,$(CORE)),/$(CORE))
TEST ?= $(CORE)_smoke_test
VERILATOR ?= $(if $(wildcard .tools/python/verilator/bin/verilator),$(abspath .tools/python/verilator/bin/verilator),verilator)
VERILATOR_COVERAGE ?= $(if $(findstring /,$(VERILATOR)),$(dir $(VERILATOR))verilator_coverage,verilator_coverage)
UVM_HOME ?= $(abspath .tools/uvm)
VERILATOR_SOLVER ?= $(if $(wildcard .tools/python/bin/z3),$(abspath .tools/python/bin/z3),z3) --in
export VERILATOR_SOLVER
# One ordered file list per target, also usable from a detached CPU folder.
ifneq ($(filter 1 2 3 4,$(CPU_NUMBER)),)
list_sources = $(addprefix cores/$(CORE)/,$(file <cores/$(CORE)/$(1).f))
RTL := $(call list_sources,rtl)
FAST := $(call list_sources,fast)
UVM := $(call list_sources,uvm)
UNIT := $(call list_sources,unit)
SOC := $(call list_sources,soc)
endif
FAST_BIN := $(BUILD)/fast/$(CORE)_tb
UVM_BIN := $(BUILD)/uvm/$(CORE)_uvm
UNIT_BIN := $(BUILD)/unit/$(CORE)_unit_tb
SOC_BIN := $(BUILD)/soc/$(CORE)_soc_tb
UVM_TESTS := $(if $(filter cpu03,$(CORE)),smoke random muldiv compressed cache selfmod fault reset latency,$(if $(filter cpu04,$(CORE)),smoke csr pmp interrupt debug reset,smoke random $(if $(filter cpu02,$(CORE)),hazard redirect) fault reset latency))

.PHONY: coverage-audit graduation qualification help bootstrap guard lint test fast-regress unit-test soc-test soc-regress uvm uvm-regress rtl-mutation regress regress-all report coverage plan curriculum-check clean
help:
	@echo 'make bootstrap          Install pinned Linux x86_64 tools locally'
	@echo 'make test CPU=2 SEED=1   Fast SV regression and independent retirement model'
	@echo 'make uvm CPU=2 TEST=cpu02_hazard_test SEED=42   UVM with assertions/coverage'
	@echo 'make regress CPU=2      Fast suite, UVM scenarios, seeds and mutations'
	@echo 'make isolated-uvm CPU=6   Build from a detached folder and run the native UVM suite'
	@echo 'make isolated-fullcore-uvm CPU=14   Exercise all four whole-core profiles'
	@echo 'make hardware-check CPU=6   Elaborate the synthesis view and check loop bounds'
	@echo 'make hardware-boundary CPU=14   Exercise synthesis-defined RTL with randomized initialization'
	@echo 'make csr-mutation CPU=5  Reproduce three interrupt defects in a disposable RTL copy'
	@echo 'make boundary CPU=6    Check architectural edge cases for one stage'
	@echo 'make flat-check        Check standalone build inputs for CPU1 through CPU21'
	@echo 'make regress-all        Run CPU1 through CPU14 regressions sequentially'
	@echo 'make unit-test CPU=3    Exhaustive C decode, iterative M and cache ownership tests'
	@echo 'make soc-test CPU=4     Execute protected MCU firmware against the SoC'
	@echo 'make unit-test CPU=5    RV64, Sv39/PMP/CSR, IEEE FP and L2 unit campaigns'
	@echo 'make soc-test CPU=5     Execute M/S/U supervisor firmware against the SoC'
	@echo 'make regress CPU=6      Coherence units, two-hart software and UVM campaigns'
	@echo 'make regress CPU=7      Pairing/predictor units, dual-issue software and UVM'
	@echo 'make regress CPU=8      Scoreboard scheduling, ISA/SMP inheritance and UVM'
	@echo 'make regress CPU=9      Tomasulo producer tags and data-in-ROB recovery'
	@echo 'make graduation CPU=9   Revalidate the complete committed CPU9 archive'
	@echo 'make regress CPU=10     Physical registers, tiny-PRF lifetime tests and UVM'
	@echo 'make regress CPU=11     Memory speculation, byte forwarding, replay and UVM'
	@echo 'make regress CPU=12     Four-wide FTQ, prediction, prefetch and UVM'
	@echo 'make regress CPU=13     Resume all fusion/cache and inherited canonical runs'
	@echo 'make wave1 CPU=14       Reproduce the preserved six-wide foundation'
	@echo 'make wave2 CPU=14       Verify integrated banking, clusters and memory resources'
	@echo 'make wave3 CPU=14       Run finite prediction/reset, UVM and formal qualification'
	@echo 'make coverage CPU=2     Merge successful UVM coverage and annotate source'
	@echo 'make report CPU=2       Record checked results and source/log hashes'
	@echo 'make wave3 CPU=16       Run CPU16 programs, memory, contention, permutations, masks, FP and resets'
	@echo 'make banks-sweep CPU=16     Check vector writes across nine lane and bank layouts'
	@echo 'make reduction-sweep CPU=16   Run FP reductions, slides, gather, stencil and UVM'
	@echo 'make traffic-sweep CPU=16   Check vector memory, peer accesses and snoop replay'
	@echo 'make pressure-sweep CPU=16  Run the shared-port two-hart workload'
	@echo 'make workloads CPU=16   Run six vector kernels and the scalar checksum'
	@echo 'make restart-sweep CPU=16   Run every translated restart and suppression case'
	@echo 'make kernel-replay CPU=16  Recheck both archived Linux kernel traces with Verilator'
	@echo 'make kernel-sweep CPU=16 LINUX_TAR=/path/linux-6.12.60.tar.xz  Boot and check V009'
	@echo 'make context-sweep CPU=16   Run the supervisor context-switch programs'
	@echo 'make plan CPU=16        Read that CPU verification suite specification'
	@echo 'make curriculum-check  Check all 28 lessons and verification plans'
	@echo 'make coverage-audit     Audit every unique CPU requirement and open interaction'
	@echo 'make backlog-check      Recheck archived CPU1-10 closure evidence and checker controls'
	@echo 'make graduation CPU=11  Require complete current evidence for every stage obligation'
	@echo 'make qualification CPU=13  Execute and bind the complete finite CPU13 contract'
	@echo 'make qualification CPU=14  Execute and bind every declared CPU14 qualification gate'
	@echo 'make graduation CPU=14  Revalidate archived CPU14 evidence without installed simulation tools'
	@echo 'make wave1 CPU=20      Check RRIP, signature training, quotas, dirty data and bank UVM'
	@echo 'make wave2 CPU=20      Add prefetch checks, paired 32-hart runs and five RTL mutations'
	@echo 'make report CPU=20     Check CPU20 cache, translation and early kernel evidence'
	@echo 'make wave1 CPU=19      Check mesh routing, framing, endpoint errors and UVM'
	@echo 'make wave2 CPU=19      Add credit stress, arbitration, mutations and 32-hart traffic'
	@echo 'make wave3 CPU=19      Run pressure, retraining, coherent sweeps and the controller proof'
	@echo 'make qualification CPU=19 LINUX_TAR=/path/linux-6.12.60.tar.xz  Reproduce the 32-hart kernel campaign'
	@echo 'make report CPU=19     Validate the standalone three-wave evidence'
	@echo 'make wave1 CPU=18      Check eight SMT tiles, permissions, data paths and address mapping'
	@echo 'make wave2 CPU=18      Add races, pressure, stale responses, ID exhaustion and RTL mutations'
	@echo 'make wave3 CPU=18      Run ordered RMW, LR/SC, replay, reset, workload and proof checks'
	@echo 'make qualification CPU=18 LINUX_TAR=/path/linux-6.12.60.tar.xz  Reproduce all three waves and kernel entries'
	@echo 'make report CPU=18     Validate the source-bound 16-hart graduation evidence'
	@echo 'make wave3 CPU=17      Rebuild shared-memory, pressure and workload experiments with all prior checks'
	@echo 'make graduation CPU=17   Revalidate the finite SMP and kernel-only campaign'
	@echo 'make kernel-sweep CPU=17 LINUX_TAR=/path/linux-6.12.60.tar.xz  Run both boot orders and G001 tests'
	@echo 'make wave3-check CPU=17  Verify the archived CPU17 campaigns and workload metrics'
	@echo 'make wave2 CPU=17      Run two-hart recovery, shared resources, vector faults and prior checks'
	@echo 'CPU15 and CPU16 kernel-only graduation checks run with make graduation CPU=N.'
	@echo 'make wave1 CPU=21      Check DRAM mappings, command boundaries and split transfers'
	@echo 'make wave2 CPU=21      Add queue stress, 64-hart execution, UVM and RTL mutations'
	@echo 'make wave3 CPU=21      Run the coherent mesh, live traffic, proofs and early Linux gate (set GUEST)'
	@echo 'make wave3-check CPU=21  Check archived CPU21 evidence without rebuilding'
	@echo 'make report CPU=21     Verify archived CPU21 graduation'
	@echo 'make test CPU=23       Nested MMU, trap, AIA, queue and DMA pressure checks'
	@echo 'make wave2 CPU=23      Add native UVM, mutants and bounded SAT'
	@echo 'make wave3 CPU=23      Run SMP, migration, Linux host, VS guest and coherent DMA'
	@echo 'make test CPU=27       Exercise the large window, recovery controls and capacity sweeps'
	@echo 'make sync-test CPU=26 GUEST_DIR=...   Run cumulative CPU24, CPU25 or CPU26'
	@echo 'make report CPU=23     Validate CPU23 evidence and show open gates'
	@echo 'make wave1 CPU=22      Four-domain NUMA, hashed homes and broadcast control'
	@echo 'make wave2 CPU=22      Add reference topology, UVM, inherited tests, mutations and SAT'
	@echo 'make wave3 CPU=22      Run 128 harts, live page relocation and two Linux leaders'
	@echo 'make report CPU=22     Validate CPU22 and its inherited evidence'
bootstrap:
	sh tools/bootstrap.sh
ifneq ($(filter 15 16,$(CPU_NUMBER)),)
# These stages have independent builds. The original CPU15 Makefile and
# historical source inventories remain bound to their archived releases.
guard:
	@test -s cores/$(CORE)/rtl.f
STAGE_MAKE = $(MAKE) -C cores/$(CORE) VERILATOR='$(VERILATOR)' UVM_HOME='$(UVM_HOME)' SEED=$(SEED) JOBS=$(JOBS)
lint:
	$(STAGE_MAKE) local-lint
test:
	$(STAGE_MAKE) local-fast
uvm:
	$(STAGE_MAKE) local-uvm
regress:
	$(STAGE_MAKE) regress
report:
	python3 tools/standalone-results.py $(CPU_NUMBER)
hardware-boundary:
	$(STAGE_MAKE) local-hardware
	$(STAGE_MAKE) hardware-test
ifeq ($(CPU_NUMBER),15)
.PHONY: ablation transport-check timer-harts wave3 wave3-check
wave3:
	PATH='$(abspath .tools/python/bin)':"$$PATH" python3 cores/cpu15/verification/final/run.py run --verilator '$(VERILATOR)' --jobs $(JOBS)
wave3-check:
	python3 cores/cpu15/verification/final/test_archive.py
	python3 tools/coverage-audit.py --cpu 15 --validate-evidence
timer-harts:
	python3 cores/cpu15/verification/harts/run.py run --verilator '$(VERILATOR)' --jobs $(JOBS)
ablation:
	python3 cores/cpu15/verification/ablation/run.py run --verilator '$(VERILATOR)' --jobs $(JOBS)
transport-check:
	python3 cores/cpu15/verification/transport/run.py run --verilator '$(VERILATOR)' --jobs $(JOBS)
regress: transport-check ablation timer-harts
report: cpu15-extended-report wave3-check
.PHONY: cpu15-extended-report
cpu15-extended-report:
	python3 cores/cpu15/verification/harts/run.py validate
	python3 cores/cpu15/verification/transport/run.py validate
	python3 cores/cpu15/verification/ablation/run.py validate
	python3 cores/cpu15/verification/ablation/test_archive.py
boundary:
	$(STAGE_MAKE) store-guard rob-proof local-fallback
else
CPU16_PROGRAMS := cores/cpu16/verification/programs
CPU16_SWEEPS := mask-sweep reset-sweep restart-sweep context-sweep workloads permute-sweep traffic-sweep pressure-sweep banks-sweep reduction-sweep window-sweep kernel-replay
.PHONY: cpu16-configuration-report wave3 wave3-check kernel-sweep $(CPU16_SWEEPS)
kernel-sweep:
	cd cores/cpu16 && JOBS=$(JOBS) VERILATOR='$(VERILATOR)' bash verification/kernel/sweep.sh '$(if $(LINUX_TAR),$(abspath $(LINUX_TAR)))'
kernel-replay:
	$(MAKE) -C cores/cpu16 -f verification/kernel/tests.mk checker VERILATOR='$(VERILATOR)' JOBS=$(JOBS)
	python3 cores/cpu16/verification/kernel/run.py replay
window-sweep:
	python3 cores/cpu16/verification/window/run.py run --verilator '$(VERILATOR)' --uvm-home '$(UVM_HOME)' --jobs $(JOBS)
reduction-sweep:
	python3 cores/cpu16/verification/reductions/run.py run --verilator '$(VERILATOR)' --uvm-home '$(UVM_HOME)' --jobs $(JOBS)
traffic-sweep pressure-sweep banks-sweep:
	python3 cores/cpu16/verification/memory/run.py run --suite $(@:-sweep=) --verilator '$(VERILATOR)' --jobs $(JOBS)
restart-sweep context-sweep workloads:
	python3 $(CPU16_PROGRAMS)/run.py run --test $(@:-sweep=) --verilator '$(VERILATOR)' --jobs $(JOBS)
permute-sweep:
	python3 cores/cpu16/verification/permute/run.py run --verilator '$(VERILATOR)' --jobs $(JOBS)
reset-sweep:
	python3 cores/cpu16/verification/reset/run.py run --verilator '$(VERILATOR)' --jobs $(JOBS)
mask-sweep:
	python3 cores/cpu16/verification/masks/run.py run --verilator '$(VERILATOR)' --jobs $(JOBS)
regress: $(CPU16_SWEEPS)
wave3: $(CPU16_SWEEPS)
	$(STAGE_MAKE) wave3
wave3-check:
	python3 cores/cpu16/verification/kernel/run.py validate
	python3 cores/cpu16/verification/kernel/test_archive.py
	python3 cores/cpu16/verification/window/run.py validate
	python3 cores/cpu16/verification/window/test_archive.py
	python3 cores/cpu16/verification/reductions/run.py validate
	python3 cores/cpu16/verification/reductions/test_archive.py
	python3 cores/cpu16/verification/memory/run.py validate
	python3 cores/cpu16/verification/memory/test_archive.py
	python3 $(CPU16_PROGRAMS)/run.py validate
	python3 $(CPU16_PROGRAMS)/test_archive.py
	python3 cores/cpu16/verification/permute/run.py validate
	python3 cores/cpu16/verification/permute/test_archive.py
	python3 cores/cpu16/verification/reset/run.py validate
	python3 cores/cpu16/verification/reset/test_archive.py
	python3 cores/cpu16/verification/masks/run.py validate
	python3 cores/cpu16/verification/masks/test_archive.py
	$(STAGE_MAKE) wave3-check
report: cpu16-configuration-report wave3-check
cpu16-configuration-report:
	python3 cores/cpu16/verification/configuration.py
	python3 cores/cpu16/verification/test_archive.py
	python3 tools/coverage-audit.py --cpu 16 --validate-evidence
boundary:
	$(STAGE_MAKE) matrix
endif

else ifeq ($(CPU_NUMBER),20)
.PHONY: wave1 wave2 wave1-check wave2-check system wave3 wave3-check kernel-sweep walk-mutation g001 mesh-kernel tag-mutation claim-test full-uvm retrain-proof
guard:
	@test -s cores/cpu20/rtl.f
CPU20_MAKE = $(MAKE) -C cores/cpu20 VERILATOR='$(VERILATOR)' UVM_HOME='$(UVM_HOME)' JOBS=$(JOBS)
lint test system uvm unit-test rtl-mutation wave1 wave2: guard
	$(CPU20_MAKE) $@ SEED=$(if $(filter file,$(origin SEED)),20,$(SEED))
fast-regress: test
uvm-regress: uvm
wave3 walk-mutation: guard
	$(CPU20_MAKE) -f verification/wave3/tests.mk $@
kernel-sweep: guard
	$(CPU20_MAKE) -f verification/wave3/tests.mk $@ LINUX_TAR='$(if $(LINUX_TAR),$(abspath $(LINUX_TAR)))' GUEST_DIR='$(if $(GUEST_DIR),$(abspath $(GUEST_DIR)))'
g001 tag-mutation claim-test full-uvm retrain-proof: guard
	$(CPU20_MAKE) -f graduation/tests.mk $@
mesh-kernel: guard
	$(CPU20_MAKE) -f graduation/tests.mk $@ LINUX_TAR='$(if $(LINUX_TAR),$(abspath $(LINUX_TAR)))' GUEST_DIR='$(if $(GUEST_DIR),$(abspath $(GUEST_DIR)))'
regress: guard
	$(CPU20_MAKE) wave2
	$(CPU20_MAKE) -f verification/wave3/tests.mk wave3
	$(CPU20_MAKE) -f graduation/tests.mk g001
wave1-check wave2-check wave3-check report: graduation
else ifeq ($(CPU_NUMBER),19)
.PHONY: wave1 wave2 wave3 wave1-check wave2-check wave3-check system kernel-sweep retrain-proof
guard:
	@test -s cores/cpu19/rtl.f
CPU19_MAKE = $(MAKE) -C cores/cpu19 VERILATOR='$(VERILATOR)' UVM_HOME='$(UVM_HOME)' JOBS=$(JOBS)
lint test system uvm unit-test rtl-mutation wave1 wave2 wave3 retrain-proof regress: guard
	$(CPU19_MAKE) $@
fast-regress: test
uvm-regress: uvm
kernel-sweep: guard
	$(CPU19_MAKE) kernel-sweep LINUX_TAR='$(if $(LINUX_TAR),$(abspath $(LINUX_TAR)))'
wave1-check wave2-check wave3-check report: graduation
else ifeq ($(CPU_NUMBER),27)
.PHONY: kernel cases sweep scale profiles combined handoff formal inherit rtl-mutation
guard:
	@test -s cores/cpu27/extension.f
CPU27_MAKE = $(MAKE) -C cores/cpu27 VERILATOR='$(VERILATOR)' UVM_HOME='$(UVM_HOME)' JOBS=$(JOBS)
test uvm cases sweep scale combined handoff profiles formal: guard
	$(CPU27_MAKE) $@
lint hardware-boundary: hardware-check
kernel regress: guard
	$(CPU27_MAKE) $(if $(filter kernel,$@),kernels,regress) LINUX_TAR='$(if $(LINUX_TAR),$(abspath $(LINUX_TAR)))' GUEST_DIR='$(if $(GUEST_DIR),$(abspath $(GUEST_DIR)))'
rtl-mutation: cases
inherit: profiles handoff scale
boundary: combined
unit-test fast-regress: test
uvm-regress: uvm
report: guard
	python3 tools/coverage-audit.py --cpu 27 --require-closed
else ifneq ($(filter 24 25 26,$(CPU_NUMBER)),)
.PHONY: wave1 wave2 wave3 kernel images formal inherit handoff sync-build sync-kernel sync-test sync-inherit
guard:
	@test -s cores/$(CORE)/sync/rtl.f
LOCAL_MAKE = $(MAKE) -C cores/$(CORE) VERILATOR='$(VERILATOR)' UVM_HOME='$(UVM_HOME)' JOBS=$(JOBS)
SYNC_MAKE = $(LOCAL_MAKE) -f sync/profiles.mk
SYNC_ARGS = LINUX_TAR='$(if $(LINUX_TAR),$(abspath $(LINUX_TAR)))' GUEST_DIR='$(if $(GUEST_DIR),$(abspath $(GUEST_DIR)))'
sync-build: guard
	$(SYNC_MAKE) build
handoff: guard
	$(SYNC_MAKE) handoff
sync-kernel: guard
	$(SYNC_MAKE) kernels $(SYNC_ARGS)
sync-inherit: guard
	$(SYNC_MAKE) profiles
sync-test system: handoff sync-kernel sync-inherit
test: handoff
	$(LOCAL_MAKE) test
unit-test boundary fast-regress: test
uvm-regress: uvm
uvm images formal inherit wave1 wave2: guard
	$(LOCAL_MAKE) $@
lint: hardware-check
	$(LOCAL_MAKE) lint
kernel: sync-kernel
wave3 regress: guard
	$(SYNC_MAKE) kernels $(SYNC_ARGS)
	$(LOCAL_MAKE) $@ LINUX_TAR='$(if $(LINUX_TAR),$(abspath $(LINUX_TAR)))' GUEST_DIR='$(if $(GUEST_DIR),$(abspath $(GUEST_DIR)),obj_dir/guest/build)'
	$(SYNC_MAKE) handoff profiles
report: guard
	python3 tools/coverage-audit.py --cpu $(CPU_NUMBER) --require-closed
else ifeq ($(CPU_NUMBER),23)
.PHONY: mmu io aia trap pressure device images litmus formal inherit wave1 wave2 wave3 kernel scale migrate replay ral-negative g001
guard:
	@test -s cores/cpu23/rtl.f
CPU23_MAKE = $(MAKE) -C cores/cpu23 VERILATOR='$(VERILATOR)' UVM_HOME='$(UVM_HOME)' JOBS=$(JOBS)
test lint mmu io aia trap pressure device images litmus uvm rtl-mutation ral-negative formal inherit wave1 wave2 scale migrate: guard
	$(CPU23_MAKE) $@
wave3 kernel regress replay: guard
	$(CPU23_MAKE) $@ LINUX_TAR='$(if $(LINUX_TAR),$(abspath $(LINUX_TAR)))' GUEST_DIR='$(if $(GUEST_DIR),$(abspath $(GUEST_DIR)))'
unit-test boundary: test
system: device scale migrate
fast-regress: wave1
uvm-regress: uvm
report: guard
	$(CPU23_MAKE) report
	python3 tools/coverage-audit.py --cpu 23 --validate-evidence
else ifeq ($(CPU_NUMBER),22)
.PHONY: wave1 wave2 wave3 wave1-check wave2-check wave3-check system kernel scale migrate formal g001 replay images litmus inherit
guard:
	@test -s cores/cpu22/rtl.f
CPU22_MAKE = $(MAKE) -C cores/cpu22 VERILATOR='$(VERILATOR)' UVM_HOME='$(UVM_HOME)' JOBS=$(JOBS) SEED=$(if $(filter file,$(origin SEED)),22,$(SEED))
lint test uvm rtl-mutation inherit formal wave1 wave2 scale migrate litmus images: guard
	$(CPU22_MAKE) $@
kernel wave3 g001 regress replay: guard
	$(CPU22_MAKE) $@ LINUX_TAR='$(if $(LINUX_TAR),$(abspath $(LINUX_TAR)))' GUEST_DIR='$(if $(GUEST_DIR),$(abspath $(GUEST_DIR)))'
unit-test boundary: test
system: scale migrate
fast-regress: wave1
uvm-regress: uvm
wave1-check wave2-check wave3-check report: graduation
else ifeq ($(CPU_NUMBER),21)
.PHONY: wave3 wave3-check wave1 wave2 wave1-check wave2-check system
guard:
	@test -s cores/cpu21/rtl.f
CPU21_MAKE = $(MAKE) -C cores/cpu21 VERILATOR='$(VERILATOR)' UVM_HOME='$(UVM_HOME)' JOBS=$(JOBS) SEED=$(SEED)
lint test system uvm rtl-mutation wave1 wave2 regress: guard
	$(CPU21_MAKE) $@
unit-test boundary: guard
	$(CPU21_MAKE) unit
fast-regress: wave1
uvm-regress: uvm
wave3: guard
	$(CPU21_MAKE) -f verification/wave3/Makefile wave3 $(if $(GUEST),GUEST="$(abspath $(GUEST))")
wave1-check wave2-check: guard
	$(CPU21_MAKE) check
wave3-check: wave2-check
	$(CPU21_MAKE) -f verification/wave3/Makefile wave3-check
	python3 tools/coverage-audit.py --cpu 21 --validate-evidence
.PHONY: g001 full-uvm bank-proof bank-mutation mesh-kernel retrain-proof
g001 full-uvm bank-proof bank-mutation retrain-proof: guard
	$(CPU21_MAKE) -f graduation/tests.mk $@
mesh-kernel: guard
	$(CPU21_MAKE) -f graduation/tests.mk $@ LINUX_TAR='$(if $(LINUX_TAR),$(abspath $(LINUX_TAR)))' GUEST_DIR='$(if $(GUEST_DIR),$(abspath $(GUEST_DIR)))'
report: graduation
else ifeq ($(CPU_NUMBER),18)
.PHONY: wave1 wave1-check wave2 wave2-check wave3 wave3-check system kernel-sweep endpoint-proof
guard:
	@test -s cores/cpu18/rtl.f
CPU18_MAKE = $(MAKE) -C cores/cpu18 VERILATOR='$(VERILATOR)' UVM_HOME='$(UVM_HOME)' JOBS=$(JOBS)
lint test system uvm rtl-mutation wave1 wave2 wave3 endpoint-proof regress: guard
	$(CPU18_MAKE) $@
fast-regress: test
uvm-regress: uvm
kernel-sweep: guard
	$(CPU18_MAKE) kernel-sweep LINUX_TAR='$(if $(LINUX_TAR),$(abspath $(LINUX_TAR)))'
wave1-check wave2-check wave3-check report: graduation
else ifeq ($(CPU_NUMBER),17)
.PHONY: wave1 wave1-check wave2 wave2-check wave3 wave3-check communication pressure workloads home-mutation service control pool vector
guard:
	@test -s cores/cpu17/rtl.f
CPU17_MAKE = $(MAKE) -C cores/cpu17 VERILATOR='$(VERILATOR)' UVM_HOME='$(UVM_HOME)' SEED=$(SEED) JOBS=$(JOBS)
lint test unit-test service uvm regress wave1 wave2 wave3 communication pressure workloads control pool vector rtl-mutation: guard
	$(CPU17_MAKE) $@
home-mutation: guard
	python3 cores/cpu17/verification/check_home.py run --verilator '$(VERILATOR)' --jobs $(JOBS)
wave3: home-mutation
fast-regress: test unit-test service
uvm-regress: uvm
report: graduation
.PHONY: kernel-sweep
kernel-sweep: guard
	@test -f '$(LINUX_TAR)' || { echo 'Provide LINUX_TAR=/path/linux-6.12.60.tar.xz' >&2; exit 2; }
	$(CPU17_MAKE) -f verification/kernel/tests.mk build inherited reference
	@set -eu; work=$$(mktemp -d); trap 'rm -rf "$$work"' EXIT; \
	  JOBS=$(JOBS) bash cores/cpu17/verification/kernel/build.sh '$(abspath $(LINUX_TAR))' "$$work"; \
	  python3 cores/cpu17/verification/kernel/run.py "$$work/build" --verilator '$(VERILATOR)' --jobs $(JOBS); \
	  python3 cores/cpu17/verification/kernel/validate.py fresh
wave1-check wave2-check wave3-check: guard
	$(CPU17_MAKE) check
	python3 cores/cpu17/verification/check_home.py check
	python3 cores/cpu17/verification/test_archive.py
	python3 tools/coverage-audit.py --cpu 17 --validate-evidence
else ifeq ($(CPU_NUMBER),14)
include tools/cpu14.mk
else ifeq ($(CPU_NUMBER),13)
include tools/cpu13.mk
# Complete CPU13 campaigns need an explicit host budget for the exhaustive
# inherited layout products. Coverage has a reporting-only adapter for source
# paths from another checkout. Both preserve the original simulation evidence.
CPU13_ORIGINAL_RUNNER := $(ADVANCED)
ADVANCED = $(if $(filter regress,$@),python3 tools/cpu13-resume.py --jobs $(JOBS) --workers $(CPU13_WORKERS),$(if $(filter coverage,$@),python3 tools/cpu13-coverage.py --verilator-coverage '$(VERILATOR_COVERAGE)',$(CPU13_ORIGINAL_RUNNER)))
else ifneq ($(filter 5 6 7 8 9 10 11 12,$(CPU_NUMBER)),)
include tools/advanced.mk
else
guard:
	@case '$(CPU)' in 1|01|2|02|3|03|4|04) ;; *) echo 'CPU$(CPU) RTL and executable verification are not implemented. Use make plan CPU=$(CPU).' >&2; exit 2;; esac
lint: guard
	$(VERILATOR) --lint-only --assert -Wall --top-module $(if $(filter cpu04,$(CORE)),cpu04_soc,$(CORE)_core) $(RTL)
$(FAST_BIN): cores/$(CORE)/fast.f $(FAST) | guard
	@mkdir -p $(BUILD)/fast
	python3 tools/evidence.py begin-build --cpu $(CPU) --tier fast --binary $(FAST_BIN) --verilator '$(VERILATOR)'
	$(VERILATOR) --binary --timing --assert --trace -Wall -j $(JOBS) --top-module $(CORE)_tb --Mdir $(BUILD)/fast -o $(CORE)_tb $(FAST) > $(BUILD)/fast-build.log 2>&1 || { tail -80 $(BUILD)/fast-build.log; exit 1; }
	python3 tools/evidence.py finish-build --binary $(FAST_BIN)
test: guard lint $(FAST_BIN)
	sh tools/run-fast.sh $(CORE) $(FAST_BIN) $(BUILD)/results/fast-seed-$(SEED).log +SEED=$(SEED)
fast-regress: guard lint $(FAST_BIN)
	sh tools/run-fast-regress.sh $(FAST_BIN) $(BUILD)/results
$(UNIT_BIN): cores/$(CORE)/unit.f $(UNIT) | guard
	@mkdir -p $(BUILD)/unit
	python3 tools/evidence.py begin-build --cpu $(CPU_NUMBER) --tier unit --binary $(UNIT_BIN) --verilator '$(VERILATOR)'
	$(VERILATOR) --binary --timing --assert --trace -Wall -j $(JOBS) --top-module $(CORE)_unit_tb --Mdir $(BUILD)/unit -o $(CORE)_unit_tb $(UNIT) > $(BUILD)/unit-build.log 2>&1 || { tail -80 $(BUILD)/unit-build.log; exit 1; }
	python3 tools/evidence.py finish-build --binary $(UNIT_BIN)
unit-test: guard $(UNIT_BIN)
	sh tools/run-unit.sh $(CORE) unit $(UNIT_BIN) $(BUILD)/results/unit.log
SOC_ASSETS := cores/cpu04/firmware/protected_demo.hex cores/cpu04/firmware/protected_demo.S cores/cpu04/firmware/protected_demo.json cores/cpu04/firmware/build_image.py
$(SOC_BIN): cores/$(CORE)/soc.f $(SOC) $(SOC_ASSETS) | guard
	@mkdir -p $(BUILD)/soc
	python3 tools/evidence.py begin-build --cpu $(CPU_NUMBER) --tier soc --binary $(SOC_BIN) --verilator '$(VERILATOR)'
	$(VERILATOR) --binary --timing --assert --trace -Wall -j $(JOBS) --top-module $(CORE)_soc_tb --Mdir $(BUILD)/soc -o $(CORE)_soc_tb $(SOC) > $(BUILD)/soc-build.log 2>&1 || { tail -80 $(BUILD)/soc-build.log; exit 1; }
	python3 tools/evidence.py finish-build --binary $(SOC_BIN)
soc-test: guard $(SOC_BIN)
	sh tools/run-unit.sh $(CORE) soc $(SOC_BIN) $(BUILD)/results/soc-seed-$(SEED)-delay-$(MAX_DELAY).log +SEED=$(SEED) +MAX_DELAY=$(MAX_DELAY)
soc-regress: guard $(SOC_BIN)
	sh tools/run-unit.sh $(CORE) soc $(SOC_BIN) $(BUILD)/results/soc-seed-1-delay-7.log +SEED=1 +MAX_DELAY=7
	sh tools/run-unit.sh $(CORE) soc $(SOC_BIN) $(BUILD)/results/soc-seed-37-delay-31.log +SEED=37 +MAX_DELAY=31
	sh tools/run-unit.sh $(CORE) soc $(SOC_BIN) $(BUILD)/results/soc-seed-257-delay-0.log +SEED=257 +MAX_DELAY=0
$(UVM_BIN): cores/$(CORE)/uvm.f $(UVM) | guard
	@test -f '$(UVM_HOME)/src/uvm_pkg.sv' || { echo 'Missing UVM 2020.3.2. Run make bootstrap or set UVM_HOME.' >&2; exit 2; }
	@mkdir -p $(BUILD)/uvm
	python3 tools/evidence.py begin-build --cpu $(CPU) --tier uvm --binary $(UVM_BIN) --verilator '$(VERILATOR)' --uvm-home '$(UVM_HOME)'
	$(VERILATOR) --binary --timing --assert --coverage --trace -j $(JOBS) --output-groups 64 --output-groups-size 33554432 -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD +define+UVM_NO_DPI +incdir+$(UVM_HOME)/src $(UVM_HOME)/src/uvm_pkg.sv $(UVM) --top-module $(CORE)_uvm_top --Mdir $(BUILD)/uvm -o $(CORE)_uvm > $(BUILD)/uvm-build.log 2>&1 || { tail -80 $(BUILD)/uvm-build.log; exit 1; }
	python3 tools/evidence.py finish-build --binary $(UVM_BIN)
uvm: guard lint $(UVM_BIN)
	sh tools/run-uvm.sh $(TEST) $(SEED) $(UVM_BIN) $(BUILD)
uvm-regress: guard lint $(UVM_BIN)
	@mkdir -p $(BUILD)/coverage
	@rm -f $(BUILD)/coverage/*.dat
	@set -e; for test in $(addprefix $(CORE)_,$(addsuffix _test,$(UVM_TESTS))); do \
	  for seed in 1 42; do sh tools/run-uvm.sh $$test $$seed $(UVM_BIN) $(BUILD); done; \
	done
	sh tools/run-uvm.sh $(CORE)_mutation_test 1 $(UVM_BIN) $(BUILD)
	@if test '$(CORE)' = cpu01; then sh tools/run-uvm.sh cpu01_duplicate_retirement_mutation_test 1 $(UVM_BIN) $(BUILD); fi
	@if test '$(CORE)' = cpu02; then sh tools/run-uvm.sh cpu02_fetch_identity_mutation_test 1 $(UVM_BIN) $(BUILD); fi
	@if test '$(CORE)' = cpu03; then sh tools/run-uvm.sh cpu03_stale_refill_mutation_test 1 $(UVM_BIN) $(BUILD); fi
	@if test '$(CORE)' = cpu04; then sh tools/run-uvm.sh cpu04_denied_store_mutation_test 1 $(UVM_BIN) $(BUILD); sh tools/run-uvm.sh cpu04_duplicate_mmio_mutation_test 1 $(UVM_BIN) $(BUILD); fi
rtl-mutation: guard
	@test '$(CORE)' = cpu02 || { echo 'Automated RTL mutations currently target CPU2. CPU1 checker mutation is in uvm-regress.' >&2; exit 2; }
	python3 tools/check-cpu02-mutations.py --verilator '$(VERILATOR)' --jobs $(JOBS)
regress: fast-regress $(if $(filter cpu03 cpu04,$(CORE)),unit-test) $(if $(filter cpu04,$(CORE)),soc-regress) uvm-regress $(if $(filter cpu02,$(CORE)),rtl-mutation) curriculum-check
report: guard
	python3 tools/report-results.py --cpu $(CPU)
coverage: guard
	@test -n "$$(find $(BUILD)/coverage -name '*.dat' -print 2>/dev/null)" || { echo 'Run make uvm-regress first.' >&2; exit 2; }
	python3 tools/evidence.py check-coverage --binary $(UVM_BIN) --directory $(BUILD)/coverage
	$(VERILATOR_COVERAGE) --write $(BUILD)/coverage-merged.dat $(BUILD)/coverage/*.dat
	$(VERILATOR_COVERAGE) --annotate $(BUILD)/coverage-annotated $(BUILD)/coverage-merged.dat
endif
.PHONY: predictor-mutation
predictor-mutation:
	@test '$(CPU_NUMBER)' = 7 || { echo 'The wrong-predictor architectural experiment targets CPU7.' >&2; exit 2; }
	python3 tools/check-cpu07-prediction.py --verilator '$(VERILATOR)' --jobs $(JOBS)
ifeq ($(CPU_NUMBER),7)
regress: predictor-mutation
endif
.PHONY: generation-mutation
generation-mutation:
	@test '$(CPU_NUMBER)' = 9 || { echo 'The missing-lifetime RTL experiment targets CPU9.' >&2; exit 2; }
	python3 tools/check-cpu09-generation.py --verilator '$(VERILATOR)' --jobs $(JOBS)
ifeq ($(CPU_NUMBER),9)
regress: generation-mutation
endif
regress-all:
	$(MAKE) regress CPU=1
	$(MAKE) regress CPU=2
	$(MAKE) regress CPU=3
	$(MAKE) regress CPU=4
	$(MAKE) regress CPU=5
	$(MAKE) regress CPU=6
	$(MAKE) regress CPU=7
	$(MAKE) regress CPU=8
	$(MAKE) regress CPU=9
	$(MAKE) regress CPU=10
	$(MAKE) regress CPU=11
	$(MAKE) regress CPU=12
	$(MAKE) regress CPU=13
	$(MAKE) regress CPU=14
plan:
	@case '$(CPU)' in ''|*[!0-9]*) echo 'CPU must be 1 through 28' >&2; exit 2;; esac; \
	  test '$(CPU)' -ge 1 && test '$(CPU)' -le 28 || exit 2; \
	  num=$$(echo '$(CPU)' | sed 's/^0*//'); core=$$(printf 'cpu%02d' "$$num"); cat "cores/$$core/verification.md"
.PHONY: isolated-uvm isolated-fullcore-uvm
ifneq ($(filter 22 23 24 25 26 27,$(CPU_NUMBER)),)
isolated-uvm: flat-check
	@set -eu; d=$$(mktemp -d); trap 'rm -rf "$$d"' EXIT; \
	  (cd cores/$(CORE) && tar cf - --exclude=obj_dir .) | tar xf - -C "$$d"; \
	  $(MAKE) -C "$$d" uvm VERILATOR='$(VERILATOR)' UVM_HOME='$(UVM_HOME)' JOBS=$(JOBS)
else ifeq ($(CPU_NUMBER),21)
isolated-uvm: flat-check
	@set -eu; d=$$(mktemp -d); trap 'rm -rf "$$d"' EXIT; \
	  (cd cores/cpu21 && tar cf - $$(cat uvm.f) *.f *.mk Makefile verification/hierarchy.mk) | tar xf - -C "$$d"; \
	  $(MAKE) -C "$$d" uvm VERILATOR='$(VERILATOR)' UVM_HOME='$(UVM_HOME)' SEED=21 JOBS=$(JOBS)
else ifneq ($(filter 15 16,$(CPU_NUMBER)),)
isolated-uvm isolated-fullcore-uvm: flat-check
	@set -eu; d=$$(mktemp -d); trap 'rm -rf "$$d"' EXIT; \
	  (cd cores/$(CORE) && tar cf - $$(cat uvm.f) *.f *.mk Makefile $(if $(filter 15,$(CPU_NUMBER)),GNUmakefile)) | tar xf - -C "$$d"; \
	  $(MAKE) -C "$$d" local-uvm VERILATOR='$(VERILATOR)' UVM_HOME='$(UVM_HOME)' SEED=$(SEED) JOBS=$(JOBS)
else
isolated-uvm isolated-fullcore-uvm: flat-check
	python3 tools/standalone-uvm.py --cpu $(CPU_NUMBER) --jobs $(JOBS) --workers $(UVM_WORKERS) \
		--verilator '$(VERILATOR)' --uvm-home '$(UVM_HOME)' $(if $(filter isolated-fullcore-uvm,$@),--full-core)

endif

.PHONY: flat-check boundary hardware-boundary hardware-check csr-mutation
flat-check:
	python3 tools/check-flat.py
	python3 tools/test-portability.py

ifeq ($(filter 15 16 17 18 19 20 21 22 23 24 25 26 27,$(CPU_NUMBER)),)
boundary hardware-boundary: guard
	python3 tools/boundary.py --cpu $(CPU_NUMBER) --verilator '$(VERILATOR)' --jobs $(JOBS) $(if $(filter hardware-boundary,$@),--hardware)

endif

csr-mutation: guard
	python3 tools/check-csr-mutations.py --cpu $(CPU_NUMBER) --verilator '$(VERILATOR)' --jobs $(JOBS)

ifeq ($(CPU_NUMBER),1)
.PHONY: byte-memory
byte-memory: guard
	python3 cores/cpu01/verification/byte-memory.py --verilator '$(VERILATOR)' --jobs $(JOBS)

.PHONY: control-check
control-check: guard
	python3 cores/cpu01/verification/control-matrix.py --verilator '$(VERILATOR)' --jobs $(JOBS)

regress: byte-memory control-check
endif

ifneq ($(filter 5 11,$(CPU_NUMBER)),)
regress: csr-mutation
endif

ifneq ($(filter 10 11 12 13 14,$(CPU_NUMBER)),)
.PHONY: queue-check
queue-check: guard
	python3 tools/check-queue-wrap.py --cpu $(CPU_NUMBER) --verilator '$(VERILATOR)'

hardware-check: queue-check
endif

hardware-check: guard
	python3 tools/rtl-hardware.py --cpu $(CPU_NUMBER) --verilator '$(VERILATOR)'

ifneq ($(filter 15 16 17 18 19 20 21 22 23 24 25 26 27,$(CPU_NUMBER)),)
regress: hardware-check
else
regress: boundary hardware-check
endif
curriculum-check: flat-check
	sh tools/check-curriculum.sh
clean:
	rm -rf build

coverage-audit:
	python3 tools/coverage-audit.py
	python3 tools/test-coverage-audit.py
	python3 tools/test-checker-negatives.py
	python3 tools/test-stage-qualification.py
	python3 tools/test-staged-build.py
	python3 tools/test-finish-stage.py
	python3 tools/test-finish-cpu13.py
	python3 tools/test-cpu13-resume.py
	python3 tools/test-cpu13-coverage.py
	python3 tools/cpu13-teaching-trace.py --check
	python3 cores/cpu12/verification/test-report-frontend-experiments.py
ifeq ($(CPU_NUMBER),13)
graduation:
	python3 tools/finish-cpu13.py
	python3 tools/coverage-audit.py --cpu 13 --require-closed

qualification:
	$(MAKE) regress CPU=13
	$(MAKE) coverage CPU=13
	$(MAKE) report CPU=13
	python3 tools/test-cpu13-fusion-smoke.py
	bash cores/cpu13/verification/formal/bootstrap.sh
	python3 cores/cpu13/verification/formal/run.py --timeout 3600
	python3 cores/cpu13/verification/formal/test_runner.py
	python3 tools/test-finish-cpu13.py
	python3 tools/test-cpu13-resume.py
	python3 tools/test-cpu13-coverage.py
	python3 tools/finish-cpu13.py --write --bind
	$(MAKE) graduation CPU=13
else ifeq ($(CPU_NUMBER),14)
graduation:
	python3 tools/coverage-audit.py --cpu 14 --require-closed

qualification:
	$(MAKE) regress CPU=14 JOBS=$(JOBS)
	$(MAKE) formal CPU=14
	$(MAKE) report CPU=14 JOBS=$(JOBS)
	python3 tools/test-cpu14-archive.py
	python3 tools/test-finish-cpu14.py
	python3 tools/test-cpu14-inherited.py
	python3 tools/test-cpu14-inherited-build-archive.py
	python3 tools/test-cpu14-inherited-optimized.py
	python3 tools/test-cpu14-inherited-frontend-matrix.py
	python3 tools/test-cpu14-inherited-publish.py
	python3 tools/finish-cpu14.py --write --bind
	$(MAKE) graduation CPU=14
else ifneq ($(filter 24 25 26 27,$(CPU_NUMBER)),)
.PHONY: g001
g001 graduation: report
qualification: regress
	$(MAKE) graduation CPU=$(CPU_NUMBER)
else ifeq ($(CPU_NUMBER),23)
g001: graduation
graduation: report
	python3 tools/coverage-audit.py --cpu 23 --require-closed
qualification: regress
	$(MAKE) graduation CPU=23
else ifeq ($(CPU_NUMBER),22)
graduation: guard
	python3 tools/coverage-audit.py --cpu 22 --require-closed
qualification: regress
	$(MAKE) graduation CPU=22
else ifeq ($(CPU_NUMBER),21)
graduation: guard
	python3 tools/coverage-audit.py --cpu 21 --require-closed

qualification: guard
	@test -f '$(LINUX_TAR)' || { echo 'Supply LINUX_TAR=/path/linux-6.12.60.tar.xz' >&2; exit 2; }
	$(MAKE) hardware-check CPU=21
	$(MAKE) wave2 CPU=21
	@set -eu; out=$$(mktemp -d "$(CURDIR)/cores/cpu21/obj_dir/guest16.XXXXXX"); \
	  JOBS=$(JOBS) bash cores/cpu21/verification/wave3/kernel/build.sh "$(abspath $(LINUX_TAR))" "$$out"; \
	  $(MAKE) wave3 CPU=21 GUEST="$$out/build"
	$(MAKE) g001 CPU=21
	$(MAKE) mesh-kernel CPU=21 GUEST_DIR=
	$(MAKE) graduation CPU=21
else ifeq ($(CPU_NUMBER),20)
graduation: guard
	python3 tools/coverage-audit.py --cpu 20 --require-closed

qualification: guard
	@test -f '$(LINUX_TAR)' || { echo 'Supply LINUX_TAR=/path/linux-6.12.60.tar.xz' >&2; exit 2; }
	$(MAKE) regress CPU=20 JOBS=$(JOBS)
	$(MAKE) kernel-sweep CPU=20 JOBS=$(JOBS) GUEST_DIR=
	$(MAKE) mesh-kernel CPU=20 JOBS=$(JOBS) GUEST_DIR=
	cd cores/cpu20 && python3 graduation/verify.py prior
	$(MAKE) graduation CPU=20
else ifeq ($(CPU_NUMBER),19)
graduation: guard
	python3 tools/coverage-audit.py --cpu 19 --require-closed

qualification: guard
	@test -f '$(LINUX_TAR)' || { echo 'Supply LINUX_TAR=/path/linux-6.12.60.tar.xz' >&2; exit 2; }
	$(MAKE) hardware-check CPU=19
	$(MAKE) wave3 CPU=19 JOBS=$(JOBS)
	$(MAKE) kernel-sweep CPU=19 JOBS=$(JOBS)
	cd cores/cpu19 && python3 verification/wave3/run3.py compare
	$(MAKE) graduation CPU=19
else ifeq ($(CPU_NUMBER),18)
graduation: guard
	python3 tools/coverage-audit.py --cpu 18 --require-closed

qualification: guard
	@test -f '$(LINUX_TAR)' || { echo 'Supply LINUX_TAR=/path/linux-6.12.60.tar.xz' >&2; exit 2; }
	$(MAKE) hardware-check CPU=18
	cd cores/cpu18 && '$(VERILATOR)' --lint-only -DSYNTHESIS -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM --unroll-count 4 -f rtl.f --top-module cpu18_system "-GLARGE=1'b1"
	$(MAKE) wave3 CPU=18 JOBS=$(JOBS)
	$(MAKE) kernel-sweep CPU=18 JOBS=$(JOBS)
	cd cores/cpu18 && python3 verification/wave3/run3.py compare
	$(MAKE) graduation CPU=18
else ifneq ($(filter 15 16,$(CPU_NUMBER)),)
# The generic bin helper expects a transient legacy summary. Validate the
# archived runs, witnesses, exclusions and controls with the stage checker.
graduation: report
	python3 tools/coverage-audit.py --cpu $(CPU_NUMBER) --validate-evidence
	python3 verification/cpu15-16-completion/check.py $(CPU_NUMBER)

.PHONY: release-lint
release-lint:
	cd cores/$(CORE) && '$(VERILATOR)' --lint-only --timing -DSYNTHESIS -f rtl/release.f --top-module $(CORE)_guarded_core

qualification: release-lint
	$(MAKE) graduation CPU=$(CPU_NUMBER)
else ifeq ($(CPU_NUMBER),17)
graduation:
	python3 tools/coverage-audit.py --cpu 17 --require-closed

qualification:
	$(MAKE) hardware-check CPU=17
	cd cores/cpu17 && '$(VERILATOR)' --lint-only -DSYNTHESIS --unroll-count 4 -f rtl.f --top-module cpu17_core "-GSYSTEM_RAM=1'b1"
	$(MAKE) wave3 CPU=17 JOBS=$(JOBS)
	$(MAKE) kernel-sweep CPU=17 JOBS=$(JOBS)
	@for file in results.json workloads.csv home-negatives.json kernel/results.json; do \
	  cmp cores/cpu17/obj_dir/$$file cores/cpu17/verification/$$file || exit 1; done
	$(MAKE) graduation CPU=17
else ifeq ($(CPU_NUMBER),10)
# CPU10 graduation composes complete archived simulation, formal and OS gates.
# Incomplete preparation or execution checkpoints cannot satisfy this target.
graduation:
	python3 tools/cpu10-backlog7-graduation.py check
	python3 tools/coverage-audit.py --cpu 10 --validate-evidence

qualification:
	$(MAKE) cpu10-completion-check
	$(MAKE) graduation CPU=10
else ifeq ($(CPU_NUMBER),9)
# CPU9 graduation uses committed native coverage and source-bound archives.
# Revalidation requires neither a simulator nor untracked build/results files.
graduation:
	python3 tools/cpu09-backlog7-graduation.py check
	python3 tools/coverage-audit.py --cpu 9 --validate-evidence

qualification:
	$(MAKE) cpu09-completion-check
else ifeq ($(CPU_NUMBER),8)
# CPU8's full source-bound archive includes the native ordinary-bin database.
# A clean checkout must not depend on an untracked build/results summary.
graduation:
	python3 tools/cpu08-backlog7-graduation.py check
	python3 tools/coverage-audit.py --cpu 8 --validate-evidence

qualification:
	$(MAKE) cpu08-completion-check
else
graduation:
	python3 tools/coverage-audit.py --cpu $(CPU_NUMBER) --require-closed

qualification:
	@case '$(CPU_NUMBER)' in 11|12) ;; *) echo 'qualification currently supports CPU11 and CPU12' >&2; exit 2;; esac
	$(MAKE) regress CPU=$(CPU_NUMBER)
	$(MAKE) coverage CPU=$(CPU_NUMBER)
	$(MAKE) report CPU=$(CPU_NUMBER)
	@if test '$(CPU_NUMBER)' = 11; then bash cores/cpu11/verification/formal/bootstrap.sh && python3 cores/cpu11/verification/formal/run.py --timeout 3600 && python3 cores/cpu11/verification/formal/test_runner.py; fi
	python3 tools/finish-stage.py --cpu $(CPU_NUMBER) --write --bind
	$(MAKE) graduation CPU=$(CPU_NUMBER)
endif

.PHONY: backlog-check backlog4-check backlog5-ten-check backlog6-nine-check cpu08-completion-check cpu09-completion-check cpu10-completion-check
backlog-check:
	python3 tools/cpu15-16-history.py
	$(MAKE) --no-print-directory graduation CPU=15
	$(MAKE) --no-print-directory graduation CPU=16
	python3 tools/check-curriculum.py
	python3 tools/coverage-audit.py
backlog4-check: backlog-check
backlog5-ten-check: backlog-check
backlog6-nine-check: backlog-check
cpu08-completion-check: backlog-check
cpu09-completion-check: backlog-check
cpu10-completion-check: backlog-check
