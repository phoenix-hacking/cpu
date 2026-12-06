# Run this CPU from its own folder; tool installation and build output are shared.
.DEFAULT_GOAL := help
.PHONY: help bootstrap lint test fast-regress uvm uvm-regress regress coverage report plan curriculum-check unit-test soc-test soc-regress
help bootstrap lint test fast-regress uvm uvm-regress regress coverage report plan curriculum-check unit-test soc-test soc-regress:
	$(MAKE) -C ../.. CPU=4 $@
