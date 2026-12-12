.PHONY: matrix mutation
matrix:
	+python3 verification/matrix.py
mutation:
	+VERILATOR=$(VERILATOR) python3 verification/mutations.py
regress: local-hardware
	$(MAKE) matrix
	$(MAKE) uvm SEEDS='1 42'
	$(MAKE) mutation

.PHONY: hardware-test validate
hardware-test:
	$(MAKE) test BUILD=obj_dir/hardware-$(VLEN)-$(LANES) OPTS='$(OPTS) -DSYNTHESIS'
validate:
	python3 ../../tools/standalone-results.py 16
