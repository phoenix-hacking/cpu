# CPU26 · Recovery on the cumulative platform

Use [cpu26_sync](rtl/cpu26_sync.sv) as the cumulative top. Its [ordered source list](rtl.f) contains 122 SystemVerilog files local to CPU26. Of those, 99 are byte-identical to files in the CPU25 design. The [lineage record](lineage.json) identifies the changed and replaced blocks and the original parallel commit.

The [current ledger](requirements.json) combines all 12 original scenarios with the cumulative G001 check. The [CPU22-based measurements](../validation.md) remain reproducible under the original local Makefile. Their gate status describes that archived experiment. The repository dispatcher checks both records.

## What connects here

The platform runs two large and two compact SMT2 tiles in the kernel test. The four NUMA domains share a coherent port between tile zero and the IOMMU. Matrix jobs retain their context, mapping generation, interrupt file and guest epoch through queueing. Context `n` uses device ID `0x20 + n`. Its 16 KiB aperture selects part of a 24-bit I/O address space. The IOMMU checks each beat. A 32-bit result updates only its selected half of an aligned 64-bit word.

A coherent device write invalidates the matching private cache line on every tile. This includes the sharing tile and applies after a directory eviction. The issue surfaced when the compact guest kept seeing a cached zero after the completion store. The arbiter records who owns each response and rotates on admission. Management drains accepted I/O before submission. The engine may hold an unissued beat across the barrier, which has to translate again afterward.

The [guest test](tb/driver.svh) revokes access during an accepted read. The next beat fails, no result is visible and interrupt reassignment rejects the stale notification. A fresh job multiplies 114 by 35. An independent DMA read verifies 3,990 in the upper word and `0x76543210` in the lower word. Interrupt 24 is claimed once from guest file 1. The driver then checks coherent IOFENCE completion from Linux.

Six replay channels carry request, response, probe, supply and both memory directions. The memory clock has a 14 ns period against a 10 ns compute period. The [handoff test](tb/handoff.sv) corrupts an in-flight request, retrains the link with its ledger retained, and requests a shootdown. It checks one result write, generation 1, renewed translation, balanced packet counts and zero outstanding work. The kernel fault run separately corrupts the first frame on each channel.

The service island holds compute in reset until the trusted boot verdict. Device admission checks the adapter's domain and assigned device. The guest experiment also presents mismatched DMA and matrix requests and requires both to remain unaccepted. The debug test grant gates link and ECC injection. Dirty directory supplies carry two SECDED codewords through the replay channel. Each of the 64 scratchpad byte slots uses the same 72-bit code with a zero-extended payload. Correction occurs before multiplication. The model trades storage density for a common checked code.

The clean and injected host-launch runs use the same guest workload. The injected run requires one corrected directory read and one corrected scratchpad read. A separate double-error test aborts the matrix before a result store, then poisons the directory, checks ten cycles of containment and restarts on cold reset with DRAM data retained. Recovery resumes with a new job. It does not resume a poisoned transaction.

## Measured results

| Kernel case | Leader | Cycles | Retired | Fabric grants | Page walks | Placements |
|---|---:|---:|---:|---:|---:|---:|
| HS Linux | 7 | 337,887 | 26,658 | 4,016 | 1,564 | 24 |
| HS launches VS Linux | 0 | 454,919 | 28,161 | 7,741 | 4,619 | 24 |
| HS launches VS with fault injection | 0 | 453,772 | 28,161 | 7,741 | 4,619 | 24 |

In the injected run the channels delivered 24,270 messages, detected 6 CRC errors and retransmitted 6 frames.

Each run reaches the instrumented Linux 6.12.60 primary and seven secondary kernel probes, checks the atomic rendezvous, vector results and placement readbacks, then parks and drains. The guest monitor uses a fixed HS/VS handoff and an experimental SBI call. The endpoint is early kernel execution. This campaign makes no userspace, general hypervisor compatibility or physical implementation claim.

The inherited suite executed 21 paired workloads per profile and seed, 84 pairs total. Three translation seeds each issued 540 queries with 506 completions and 34 cancellations. The separate stage UVM campaign exercised 64 items in 64 cross bins with zero errors and zero fatals. UVM covers the original stage-specific interface. The cumulative checks use self-checking SystemVerilog, including both processor specializations. The 64-tile hardware check elaborated the design and inspected 596 bounded loops. Only four tiles ran the integrated kernel.

The [audit](report.py) checks 58 measured cells and rejects 58 single-observation omissions. See [observations](observations.json) and [source hashes and metrics](results.json). The root check also follows predecessor evidence through CPU23. Earlier proof, mutation and large-system runs are reused from the source-bound archives. They do not establish exhaustive coverage of this configuration.

## Reproduction

From the repository root with Verilator 5.054, Accellera UVM 2020.3.2 and the toolchain in [pinned.json](kernel/pinned.json) available, run the following targets. The first needs only the archived evidence and its checkers.

```sh
make graduation CPU=26
make hardware-check CPU=26
make uvm CPU=26
make sync-test CPU=26 JOBS=3 LINUX_TAR=/path/to/linux-6.12.60.tar.xz
```

Use `GUEST_DIR=/path/to/guest/build` in place of `LINUX_TAR` to reuse a verified build. From a detached CPU directory, use `make -f sync/profiles.mk handoff profiles kernels GUEST_DIR=/path/to/guest/build` and `python3 sync/report.py`. Within the repository, `python3 sync/replay.py /path/to/guest/build` from this CPU's directory compares fresh observations with the saved run. Its optional `--refresh` writes a new record after the checks pass.
