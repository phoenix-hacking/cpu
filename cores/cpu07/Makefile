# CPU7 owns the implementation, lessons and verification sources in this folder.
.DEFAULT_GOAL := help
.PHONY: help bootstrap lint test fast-regress unit-test uvm uvm-regress regress predictor-mutation coverage report plan curriculum-check
help bootstrap lint test fast-regress unit-test uvm uvm-regress regress predictor-mutation coverage report plan curriculum-check:
	$(MAKE) -C ../.. CPU=7 $@
