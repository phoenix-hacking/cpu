.PHONY: matrix mutation
matrix:
	+python3 verification/matrix.py
mutation:
	+VERILATOR=$(VERILATOR) python3 verification/mutations.py
regress: local-hardware geometry
	$(MAKE) hardware-test SEEDS='1 42'
	$(MAKE) ooo-regress
	$(MAKE) matrix
	$(MAKE) uvm JOBS=1 SEEDS='1 42'
	$(MAKE) mutation
	$(MAKE) wave3

.PHONY: hardware-test validate
hardware-test:
	$(MAKE) test BUILD=obj_dir/hardware-$(VLEN)-$(LANES)$(if $(filter-out 2,$(WRITE_BANKS)),-b$(WRITE_BANKS)) OPTS='$(OPTS) -DSYNTHESIS'
validate:
	python3 verification/configuration.py
	python3 ../../tools/standalone-results.py 16

# Full scalar host and vector engine. ooo.f is a self-contained synthesis list.
WIDTH ?= 4
HOSTDIR := obj_dir/ooo-$(WIDTH)-$(VLEN)-$(LANES)
HOSTFLAGS := --unroll-count 4 --assert -GWIDTH=$(WIDTH) $(OPTS) -Wall \
  -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY -Wno-PINMISSING
.PHONY: ooo-lint ooo-test
ooo-lint:
	$(VERILATOR) --lint-only -DSYNTHESIS $(HOSTFLAGS) -f ooo.f --top-module cpu16_ooo
$(HOSTDIR)/sim: ooo.f $(strip $(file <ooo.f)) tb/cpu16_ooo_tb.sv verification.mk
	mkdir -p $(HOSTDIR)
	$(VERILATOR) --binary --timing $(HOSTFLAGS) --output-split-cfuncs 500 \
	  --output-groups 48 --output-groups-size 8388608 -j $(JOBS) \
	  -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' -f ooo.f tb/cpu16_ooo_tb.sv \
	  --top-module cpu16_ooo_tb --Mdir $(HOSTDIR) -o sim
ooo-test: $(HOSTDIR)/sim
	@set -eu; ulimit -c 0; for s in $(SEEDS); do \
	  log=$(HOSTDIR)/seed-$$s.log; \
	  timeout 180 $< +SEED=$$s >$$log 2>&1 || { tail -25 $$log; exit 1; }; \
	  grep '^CPU16_OOO_PASS ' $$log; done


.PHONY: ooo-regress
ooo-regress:
	$(MAKE) ooo-lint ooo-test WIDTH=4 SEEDS='1 42'
	$(MAKE) ooo-lint ooo-test WIDTH=6 SEEDS='1 42'

include geometry.mk
include fp.mk
