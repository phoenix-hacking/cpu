# Exhaustive decode checks for the finite dimensions described in validation.md.
GEODIR := obj_dir/geometry-$(VLEN)
.PHONY: geometry geometry-test
geometry:
	$(MAKE) geometry-test VLEN=128
	$(MAKE) geometry-test VLEN=256
$(GEODIR)/sim: rtl.f $(strip $(file <rtl.f)) tb/cpu16_geometry_tb.sv geometry.mk
	mkdir -p $(GEODIR)
	$(VERILATOR) --binary --timing --assert -GVLEN=$(VLEN) -j $(JOBS) \
	  -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM --top-module cpu16_geometry_tb \
	  -f rtl.f tb/cpu16_geometry_tb.sv --Mdir $(GEODIR) -o sim
geometry-test: $(GEODIR)/sim
	@set -eu; ulimit -c 0; log=$(GEODIR)/decode.log; \
	  timeout 180 $< >$$log 2>&1 || { tail -10 $$log; exit 1; }; \
	  grep '^CPU16_GEOMETRY_PASS ' $$log
