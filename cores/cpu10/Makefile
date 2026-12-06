CPU := 10
.PHONY: help test regress lint unit-test inherited-test smp-test execution-test uvm uvm-regress coverage report
help test regress lint unit-test inherited-test smp-test execution-test uvm uvm-regress coverage report:
	$(MAKE) -C ../.. $@ CPU=$(CPU)
