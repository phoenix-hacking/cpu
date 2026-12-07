# Run every command from this CPU's own folder.
.DEFAULT_GOAL := help
.PHONY: help
%:
	$(MAKE) -C ../.. CPU=13 $@
help:
	$(MAKE) -C ../.. CPU=13 help
