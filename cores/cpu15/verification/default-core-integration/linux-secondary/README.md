# Linux secondary-hart entry on the exact CPU15 release candidate

The same independent cold boot as the [candidate boot-hart Sv39 receipt](../linux-sv39/receipt.json) now reaches Linux on both harts. The model-bound observer records both harts executing Linux in supervisor mode with Sv39 active and growing retirement counts across distinct saved cycle boundaries.

This evidence identifies the actual release-candidate RTL rather than the [original compatibility simulation](../../linux/platform/linux-smp/secondary-entry/README.md). The later inventory-only correction does not alter the simulated RTL. No userspace, complete kernel init, shared workload, or CPU15 stage graduation is claimed here. Raw guest state and the seed-bearing device tree are not included.
