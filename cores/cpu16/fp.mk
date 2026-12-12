FPDIR := $(BUILD)/fp
.PHONY: fp-test wave3 wave3-check
$(FPDIR)/sim: fp.f $(strip $(file <fp.f)) fp.mk
	mkdir -p $(FPDIR)
	$(VERILATOR) --binary --timing --assert $(ENGINE) -j $(JOBS) \
	  -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC --output-groups 12 \
	  --top-module cpu16_fp_tb -f fp.f --Mdir $(FPDIR) -o sim
fp-test: $(FPDIR)/sim
	@set -eu; ulimit -c 0; for s in $(SEEDS); do \
	  log=$(FPDIR)/seed-$$s.log; \
	  timeout 240 $< +SEED=$$s >$$log 2>&1 || { tail -10 $$log; exit 1; }; \
	  grep '^CPU16_FP_PASS ' $$log; done
wave3:
	+python3 verification/fp/run.py run --verilator '$(VERILATOR)' --jobs $(JOBS)
wave3-check:
	python3 verification/fp/run.py validate
	python3 verification/fp/test_archive.py
