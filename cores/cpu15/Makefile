SHELL := /bin/sh
.DEFAULT_GOAL := help
ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../..)
JOBS ?= 2
RUN := cd '$(ROOT)' && python3 cores/cpu15/verification/run-wave1.py
.PHONY: help bootstrap lint test wave1 validate formal
help:
	@echo 'CPU15 wave one: standalone value-prediction and validation components'
	@echo 'make -C cores/cpu15 bootstrap'
	@echo 'make -C cores/cpu15 wave1 JOBS=2   Execute and archive the complete component campaign'
	@echo 'make -C cores/cpu15 validate       Check the published source-bound evidence'
	@echo 'Full CPU15 core integration, runahead and stage graduation remain open.'
bootstrap:
	cd '$(ROOT)' && sh tools/bootstrap-cpu14-wave3.sh
	cd '$(ROOT)' && sh cores/cpu14/verification/formal/bootstrap.sh
lint:
	$(RUN) lint
test:
	$(RUN) test --jobs $(JOBS)
formal:
	cd '$(ROOT)' && python3 cores/cpu15/verification/formal-wave1/run.py run
wave1:
	$(RUN) run --jobs $(JOBS) --publish
validate:
	$(RUN) validate
