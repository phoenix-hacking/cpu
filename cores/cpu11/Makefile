# Run every command from this CPU's own folder.
.DEFAULT_GOAL := help
.PHONY: help csr-check
%:
	$(MAKE) -C ../.. CPU=11 $@
help:
	$(MAKE) -C ../.. CPU=11 help

# A bounded final-state experiment; this does not claim stage graduation.
csr-check:
	$(MAKE) -C ../.. CPU=11 fast-regress
	$(MAKE) -C ../.. CPU=11 inherited-test
	python3 verification/check-csr-state.py
