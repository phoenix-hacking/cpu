# CPU5–12 manifests contain ordered sources, checked campaigns and exact failures.
ADVANCED := python3 tools/advanced.py --cpu $(CPU_NUMBER) --verilator '$(VERILATOR)' --verilator-coverage '$(VERILATOR_COVERAGE)' --uvm-home '$(UVM_HOME)' --jobs $(JOBS) --seed $(SEED) --max-delay $(MAX_DELAY) --test $(TEST)
.PHONY: guard lint test fast-regress unit-test arch-test fp-test l2-test soc-test soc-regress inherited-test smp-test execution-test uvm uvm-regress regress coverage report
guard:
	@test -s cores/$(CORE)/verification/sources.json
lint test fast-regress unit-test arch-test fp-test l2-test soc-test soc-regress inherited-test smp-test execution-test uvm uvm-regress coverage report:
	$(ADVANCED) $@
regress:
	$(ADVANCED) regress
	$(MAKE) curriculum-check
