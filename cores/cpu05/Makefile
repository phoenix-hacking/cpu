# All implementation, stimulus, UVM classes and evidence for this CPU live here.
.DEFAULT_GOAL := help
.PHONY: help bootstrap lint test fast-regress unit-test arch-test fp-test l2-test soc-test soc-regress uvm uvm-regress regress coverage report plan curriculum-check
help bootstrap lint test fast-regress unit-test arch-test fp-test l2-test soc-test soc-regress uvm uvm-regress regress coverage report plan curriculum-check:
	$(MAKE) -C ../.. CPU=5 $@
