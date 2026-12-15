# CPU15 standalone core

Use **cpu15_guarded_core** from [rtl/release.f](rtl/release.f) for the
[graduated configuration](../../verification/cpu15-16-completion/README.md).
The release top instantiates the same **cpu15_core** from [rtl.f](rtl.f)
used by the standalone campaigns below. It enforces dispatch lifetime and
blocks new allocations until a retained trigger has returned. The ordered lists select only files in this directory.
They build without a CPU14 checkout, generated source variants or a Git
history. Some modules retain lesson numbers for comparison. Old integrated,
closure and policy builds are separate source selections. Compiling a glob
would combine incompatible module definitions.

| Command from the repository root | Purpose |
|---|---|
| `make hardware-check CPU=15` | Check hardware tokens and loop bounds, then elaborate the synthesis view |
| `make hardware-boundary CPU=15 SEEDS="1 42"` | Exercise the hardware view on wrong-value recovery |
| `make test CPU=15 WIDTH=6 SEED=42` | Selective dependent reissue with an independent retirement model |
| `make boundary CPU=15 WIDTH=4` | Interrupt fallback and the two Z3 projections |
| `make uvm CPU=15 WIDTH=4` | Accellera UVM policy campaign |
| `make -C cores/cpu15 local-runahead-uvm WIDTH=6` | Runahead, warm resets, poison, store and late-response monitoring |
| `make -C cores/cpu15 local-active WIDTH=4` | Repeated warm reset with matching and mismatching prediction validation |
| `make timer-harts CPU=15` | Check both live harts, four delivery modes and intentionally bad interrupt handlers |
| `make transport-check CPU=15` | Exercise all 65,536 transport tags, provider reuse, seeded epoch exhaustion and two broken controls |
| `make ablation CPU=15` | Run all four workloads with prediction and runahead independently enabled and disabled, then inject a validation error |
| `make regress CPU=15 JOBS=2` | Both widths, both seeds, all five profiles, focused proofs, transport checks, timer interrupts and ablations |
| `make wave3 CPU=15 JOBS=2` | Run the [extended campaigns](verification/final/README.md) and rebuild their evidence |
| `make wave3-check CPU=15` | Recompute the scenario products and reject corrupted evidence |
| `make report CPU=15` | Check the published [results](verification/standalone-results.json) against the source files |

Run `make bootstrap` at the root for the pinned tools. For a detached build,
provide `VERILATOR`, `UVM_HOME` and `Z3` and use GNU Make inside this
directory. The original Makefile is retained as an input to the historical
wave-one archive. GNUmakefile selects the current standalone targets.

## Recovery rules

The core incorporates the previously tested selective-repair and 64-bit
warm-epoch candidate with local copies of the updated scalar blocks. It
qualifies an integer head load with both value and ordering checks.
In a settled centralized integer window the actual load value can replace
a wrong prediction. The backend invalidates dependent results, reacquires
their operands and keeps independent completed work. Unsafe windows,
interrupts and conflicting recovery use inclusive replay. The retry path
suppresses immediate prediction of the failed instance. The bounded
deferral is four cycles. The transport provider must certify the reuse
barrier. Exhausting the warm epoch locks the guard rather than wrapping.

Runahead checkpoints the committed integer and FP state. It is restricted
to hart zero, centralized mode, eligible head misses and the bare machine
profile described in the [engine contract](rtl/runahead_integrated/engine-contract.md).
The speculative store buffer never directly writes coherent memory.
The LSQ can already be holding a normal store offer before the barrier.
The entry gate now checks the registered request and waits until a write
offer is gone, including on the edge accepting that write. During runahead
the formation gate blocks new writes. Separate assertions check both the
barrier and the exploratory fill against a write offer.

The retirement head advances through a fixed WIDTH-bounded loop. Assertions
and parameter checks are removed in the synthesis view. No physical timing,
area, power, CDC or tapeout claim follows from these checks.

## Evidence boundaries

[Current measured results](standalone-validation.md) apply to this file
selection only. The [original stage plan](verification.md) still controls
graduation. Older scripts and their inventory files describe historical
paths and source hashes. For example, the original wave-one validator
requires the then-current CPU14 source tree and exactly two CPU15 root RTL
files. Reproduce it in a detached checkout of
[a7b9ce0](https://github.com/phoenix-hacking/cpu/commit/a7b9ce080abaa11a11f5e146da214dead12bf55d)
using `make -C cores/cpu15 validate`. Its archive was revalidated there with
six positives and three expected negatives. That result has no execution
credit in this standalone matrix.
