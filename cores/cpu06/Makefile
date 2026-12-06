# Run this stage from its own folder; shared tools retain CPU-specific outputs.
.DEFAULT_GOAL := help
.PHONY: help bootstrap lint test fast-regress unit-test uvm uvm-regress regress coverage report plan curriculum-check
help bootstrap lint test fast-regress unit-test uvm uvm-regress regress coverage report plan curriculum-check:
	$(MAKE) -C ../.. CPU=6 $@
