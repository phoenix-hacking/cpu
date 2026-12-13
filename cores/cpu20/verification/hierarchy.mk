# Verilator 5.054 generates two ordinary targets for one block invocation.
# Serialize just the coordinator to avoid duplicate writes to the same header.
# The submakes compiling independent C++ objects retain the requested JOBS.
ifneq ($(filter hier_build,$(MAKECMDGOALS)),)
.NOTPARALLEL:
endif
