# CPU15 release candidate: boot-hart Linux Sv39

The exact release-candidate cold run from the [physical entry receipt](../linux-entry/receipt.json) reached virtual-address kernel execution on hart 1. At two saved cycle boundaries, the candidate-model observer found hart 1 in S-mode with satp.MODE=8, increasing supervisor retirements, and distinct high virtual PCs. The addresses resolve in the pinned Linux ELF to the device-tree traversal routines identified in the receipt.

The Linux run has speculation disabled. Hart 0 was still in firmware; neither hart had retired a userspace instruction at these checkpoints. This is not Linux SMP, init, userspace or CPU15 sign-off. Saved RAM and the seed-bearing device tree are not included.
