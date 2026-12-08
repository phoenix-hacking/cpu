# CPU14 wave one is executable; complete-stage qualification remains open.
CPU14_WAVE1 := python3 tools/cpu14-wave1.py --verilator '$(VERILATOR)' --jobs $(JOBS)
.PHONY: guard lint test unit-test fast-regress regress wave1 report coverage uvm uvm-regress
guard:
	@test -s cores/cpu14/verification/sources.json
lint: guard
	$(CPU14_WAVE1) lint
test fast-regress: guard
	$(CPU14_WAVE1) test --group core
unit-test: guard
	$(CPU14_WAVE1) test --group backend
	$(CPU14_WAVE1) test --group operand
wave1 regress: guard
	$(CPU14_WAVE1) wave1 --publish
	python3 tools/test-cpu14-wave1.py
	$(MAKE) curriculum-check
report: guard
	$(CPU14_WAVE1) report --publish
coverage uvm uvm-regress:
	@echo 'CPU14 wave one records independent SV observations. Complete UVM/native coverage and stage qualification are scheduled for later waves.' >&2
	@exit 2
