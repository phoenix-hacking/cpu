# CPU14 engineering waves remain distinct from complete-stage qualification.
CPU14_WAVE1 := python3 tools/cpu14-wave1.py --verilator '$(VERILATOR)' --jobs $(JOBS)
CPU14_WAVE2 := python3 tools/cpu14-wave2.py --verilator '$(VERILATOR)' --jobs $(JOBS)
.PHONY: guard lint test unit-test fast-regress regress wave1 wave2 report coverage uvm uvm-regress bootstrap14
guard:
	@test -s cores/cpu14/verification/wave2-sources.json
bootstrap14:
	sh tools/bootstrap-cpu14.sh
lint: guard
	$(CPU14_WAVE2) lint
test fast-regress: guard
	$(CPU14_WAVE2) test --group core
unit-test: guard
	$(CPU14_WAVE2) test --group backend
	$(CPU14_WAVE2) test --group operand
	$(CPU14_WAVE2) test --group memory
wave1: guard
	$(CPU14_WAVE1) wave1 --publish
	python3 tools/test-cpu14-wave1.py
	$(MAKE) curriculum-check
wave2 regress: guard
	$(CPU14_WAVE2) wave2 --publish
	python3 tools/test-cpu14-wave2.py
	$(MAKE) curriculum-check
report: guard
	$(CPU14_WAVE2) report --publish
coverage uvm uvm-regress:
	@echo 'CPU14 waves record independent SV observations. Complete UVM/native coverage and stage qualification remain wave-three gates.' >&2
	@exit 2
