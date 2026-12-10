SHELL := /bin/sh
.DEFAULT_GOAL := help
JOBS ?= 2
.PHONY: help bootstrap recovery adapter-formal verify validate
help:
	@echo 'CPU15 additive integrated recovery and actual-adapter proof campaign'
	@echo 'Run from the repository root: make -f cores/cpu15/recovery.mk verify JOBS=2'
	@echo 'Full CPU15 graduation remains open; see CPU15_STATUS.md.'
bootstrap:
	sh tools/bootstrap-cpu14-wave3.sh
	sh cores/cpu14/verification/formal/bootstrap.sh
recovery:
	python3 cores/cpu15/verification/recovery/test_runner.py
	python3 cores/cpu15/verification/recovery/run.py run --jobs $(JOBS)
	python3 cores/cpu15/verification/recovery/test_archive.py
adapter-formal:
	python3 cores/cpu15/verification/formal-adapter/run.py run
	python3 cores/cpu15/verification/formal-adapter/test_archive.py
verify: recovery adapter-formal
validate:
	python3 cores/cpu15/verification/recovery/run.py validate
	python3 cores/cpu15/verification/formal-adapter/run.py validate
