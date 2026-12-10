SHELL := /bin/sh
.DEFAULT_GOAL := help
JOBS ?= 1
ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../..)
.PHONY: help bootstrap recovery trigger prediction explorer control policy adapter-pressure adapter-formal verify validate report graduation
help:
	@echo 'CPU15 current actual-core and explorer qualification'
	@echo 'Run from the repository root: make -f cores/cpu15/current.mk verify JOBS=1'
	@echo 'Targets: recovery trigger prediction explorer control policy adapter-pressure adapter-formal validate report graduation'
	@echo 'validate checks published source-bound evidence; graduation fails while full-stage obligations remain open.'
bootstrap:
	cd '$(ROOT)' && sh tools/bootstrap-cpu14-wave3.sh
	cd '$(ROOT)' && sh cores/cpu14/verification/formal/bootstrap.sh
recovery:
	cd '$(ROOT)' && python3 cores/cpu15/verification/recovery/test_runner.py
	cd '$(ROOT)' && python3 cores/cpu15/verification/recovery/run.py run --jobs $(JOBS)
	cd '$(ROOT)' && python3 cores/cpu15/verification/recovery/test_archive.py
trigger:
	cd '$(ROOT)' && python3 cores/cpu15/verification/trigger-completion/test_runner.py
	cd '$(ROOT)' && python3 cores/cpu15/verification/trigger-completion/run.py run --jobs $(JOBS)
	cd '$(ROOT)' && python3 cores/cpu15/verification/trigger-completion/test_archive.py
prediction:
	cd '$(ROOT)' && python3 cores/cpu15/verification/prediction-completion/run.py run
	cd '$(ROOT)' && python3 cores/cpu15/verification/prediction-completion/test_validator.py
explorer:
	cd '$(ROOT)' && python3 cores/cpu15/verification/explorer-completion/run.py run --jobs $(JOBS)
	cd '$(ROOT)' && python3 cores/cpu15/verification/explorer-completion/test_validator.py
control:
	cd '$(ROOT)' && python3 cores/cpu15/verification/control-completion/test_runner.py
	cd '$(ROOT)' && python3 cores/cpu15/verification/control-completion/run.py run --jobs $(JOBS)
policy:
	cd '$(ROOT)' && python3 cores/cpu15/verification/policy-completion/test_runner.py
	cd '$(ROOT)' && python3 cores/cpu15/verification/policy-completion/run.py run --jobs $(JOBS)
	cd '$(ROOT)' && python3 cores/cpu15/verification/policy-completion/test_archive.py
adapter-pressure:
	cd '$(ROOT)' && python3 cores/cpu15/verification/adapter-pressure/run.py run --jobs $(JOBS)
	cd '$(ROOT)' && python3 cores/cpu15/verification/adapter-pressure/test_validator.py
adapter-formal:
	cd '$(ROOT)' && python3 cores/cpu15/verification/formal-adapter/run.py run
	cd '$(ROOT)' && python3 cores/cpu15/verification/formal-adapter/test_archive.py
verify: recovery trigger prediction explorer control policy adapter-pressure adapter-formal
	cd '$(ROOT)' && python3 cores/cpu15/verification/current/run.py report
validate:
	cd '$(ROOT)' && python3 cores/cpu15/verification/current/run.py validate
report:
	cd '$(ROOT)' && python3 cores/cpu15/verification/current/run.py report
graduation:
	cd '$(ROOT)' && python3 cores/cpu15/verification/current/run.py graduation
