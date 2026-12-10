SHELL := /bin/sh
.DEFAULT_GOAL := help
ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../../../..)
JOBS ?= 2
ONLY ?=
RUN := cd '$(ROOT)' && python3 cores/cpu15/verification/closure/run.py
.PHONY: help validate legacy-validate test lint publish report
help:
	@echo 'CPU15 additional implementation and verification'
	@echo 'make validate       Revalidate saved evidence; run no simulations'
	@echo 'make test ONLY=...  Execute only a named new partition'
	@echo 'make lint           Strict lint of new production configurations'
	@echo 'make publish        Package and validate already executed new results'
	@echo 'make report         Summarize archived four-way measurements'
	@echo 'The original full-stage requirement register remains authoritative.'
validate:
	$(RUN) validate
legacy-validate:
	cd '$(ROOT)' && python3 cores/cpu15/verification/wave3/run.py validate
test:
	@test -n '$(ONLY)' || { echo 'Set ONLY to a new partition; use run.py inventory to list them.' >&2; exit 2; }
	$(RUN) test --only '$(ONLY)' --jobs $(JOBS)
lint:
	$(RUN) lint
publish:
	$(RUN) publish
report:
	cd '$(ROOT)' && python3 tools/cpu15-archived-summary.py
