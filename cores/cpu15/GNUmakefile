# Keep the original wave-one Makefile byte-identical for archival validation.
JOBS ?= 2
include standalone.mk
.DEFAULT_GOAL := standalone-help
Z3 ?= $(if $(wildcard ../../.tools/python/bin/z3),../../.tools/python/bin/z3,z3)

.PHONY: standalone-help store-guard rob-proof regress uvm
standalone-help:
	@echo 'CPU15 standalone core: local-hardware, local-fast, local-fallback, local-uvm, local-runahead-uvm'
	@echo 'Select WIDTH=4 or 6 and SEEDS="1 42". Run regress for the full standalone matrix.'
	@echo 'Use the original Makefile in the pinned wave-one checkout for historical validation.'
store-guard:
	python3 verification/standalone/store_guard.py . $(Z3) obj_dir/store-guard
rob-proof:
	python3 verification/standalone/rob.py $(Z3) obj_dir/rob
regress: store-guard rob-proof local-regress
uvm: local-uvm
TOP_active := cpu15_policy_active_reset_tb
PASS_active := CPU15_ACTIVE_PASS
.PHONY: local-active active-regress
local-active:
	$(MAKE) local-run PROFILE=active
active-regress:
	$(MAKE) local-active WIDTH=4 SEEDS='1 42'
	$(MAKE) local-active WIDTH=6 SEEDS='1 42'
regress: active-regress

.PHONY: help lint test hardware-test validate
help: standalone-help
lint: local-lint
test: local-fast
validate:
	python3 ../../tools/standalone-results.py 15
hardware-test:
	$(MAKE) local-run PROFILE=fast SIMDIR=obj_dir/hardware-$(WIDTH) VFLAGS='$(VFLAGS) -DSYNTHESIS'
