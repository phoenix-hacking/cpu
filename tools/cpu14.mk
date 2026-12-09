# Preserved engineering waves and complete finite-stage qualification.
CPU14_WAVE1 := python3 tools/cpu14-wave1.py --verilator '$(VERILATOR)' --jobs $(JOBS)
CPU14_WAVE2 := python3 tools/cpu14-wave2.py --verilator '$(VERILATOR)' --jobs $(JOBS)
CPU14_WAVE3 := python3 tools/cpu14-wave3.py --verilator '$(VERILATOR)' --jobs $(JOBS)
CPU14_BANKED_CACHE := python3 tools/cpu14-banked-cache.py --verilator '$(VERILATOR)' --jobs $(JOBS)
.PHONY: banked-cache
banked-cache: guard
	$(CPU14_BANKED_CACHE) wave3

.PHONY: guard lint test unit-test fast-regress regress wave1 wave2 wave3 formal formal-original formal-issue supplements inherited report coverage uvm uvm-regress bootstrap14 bootstrap14-formal
guard:
	@test -s cores/cpu14/verification/wave3-sources.json
bootstrap14:
	sh tools/bootstrap-cpu14-wave3.sh
bootstrap14-formal:
	sh cores/cpu14/verification/formal/bootstrap.sh
lint: guard
	$(CPU14_WAVE3) lint
test fast-regress: guard
	$(CPU14_WAVE3) test --group core
unit-test: guard
	$(CPU14_WAVE3) test --group uvm
	$(CPU14_WAVE3) test --group operand
	$(CPU14_WAVE3) test --group memory
	$(CPU14_WAVE3) test --group prediction
	$(CPU14_WAVE3) test --group reset
wave1: guard
	$(CPU14_WAVE1) wave1 --publish
	python3 tools/test-cpu14-wave1.py
	$(MAKE) curriculum-check
wave2: guard
	$(CPU14_WAVE2) wave2 --publish
	python3 tools/test-cpu14-wave2.py
	$(MAKE) curriculum-check
wave3: guard
	$(CPU14_WAVE3) wave3 --publish
	python3 tools/test-cpu14-wave3.py
	$(MAKE) formal-original CPU=14
	$(MAKE) curriculum-check
regress: guard
	$(CPU14_WAVE3) wave3 --publish
	python3 tools/test-cpu14-wave3.py
	$(MAKE) supplements CPU=14 JOBS=$(JOBS)
	$(MAKE) inherited CPU=14 JOBS=$(JOBS)
supplements: guard
	@set -e; for campaign in banked-cache dtlb search-isolation bounded-memory recovery-composition backend-reset; do \
	  python3 tools/cpu14-$$campaign.py wave3 --publish --verilator '$(VERILATOR)' --jobs $(JOBS); \
	done
inherited: guard
	python3 tools/cpu14-inherited-frontend-matrix.py regress --resume --verilator '$(VERILATOR)' --uvm-home '$(UVM_HOME)' --jobs $(JOBS)
	python3 tools/cpu14-inherited-optimized.py --width regress --resume --verilator '$(VERILATOR)' --uvm-home '$(UVM_HOME)' --jobs $(JOBS)
formal: formal-original formal-issue
formal-original: guard
	python3 cores/cpu14/verification/formal/run.py --timeout 600
	python3 cores/cpu14/verification/formal/test_runner.py
	python3 cores/cpu14/verification/formal/run.py --validate
formal-issue: guard
	python3 cores/cpu14/verification/formal-issue/run.py --timeout 1800
	python3 cores/cpu14/verification/formal-issue/test_runner.py
	python3 tools/cpu14-formal-archive.py --suite issue
report coverage: guard
	$(CPU14_WAVE3) report --publish
	@set -e; for campaign in banked-cache dtlb search-isolation bounded-memory recovery-composition backend-reset; do \
	  python3 tools/cpu14-$$campaign.py report --publish --verilator '$(VERILATOR)' --jobs $(JOBS); \
	done
	python3 tools/cpu14-inherited.py archive
	python3 tools/cpu14-inherited-width.py archive
	python3 tools/cpu14-inherited-width.py union
	python3 tools/cpu14-inherited-build-archive.py prepare
uvm uvm-regress: guard
	$(CPU14_WAVE3) test --group uvm
