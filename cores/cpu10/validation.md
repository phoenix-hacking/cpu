# CPU10 executed verification

## Current qualification status

The [current publication](../../verification/cpu10-completion/README.md)
revalidates 21 checked requirements, all twelve mandatory scenarios, 56 declared
runs and all **57/57 ordinary native UVM bins** from the complete portable
archives. The earlier 54/57 result below is retained as historical evidence.

G009 is checked by the [complete cold two-hart OpenSBI/Linux archive](verification/backlog7/boot/results.json):
102,195,372 RTL cycles, 21 contiguous segments, supervisor and userspace
execution on both harts, and the checked shared atomic result of 1,024.
The original archive validator and all 44 damaged-evidence controls pass.

G008 passed [73 formal checks](../../verification/cpu10-completion/formal.md) on the two-entry backend with 34 physical registers per namespace. Safety permits arbitrary delays. Eventual drain assumes fair request, response and retirement service after allocation stops.

G007 binds all ten original clauses to [205 graduation checks](verification/backlog7/graduation/qualification.json). The [annotated trace](verification/backlog7/graduation/teaching-trace.md) follows a physical value that remains protected after its producer retires. All original requirements are checked. This finite qualification excludes unrestricted ISA, geometry, timing and silicon signoff.

```sh
make graduation CPU=10
make cpu10-completion-check
```

## Earlier declared campaign

> This record describes the earlier implementation. See [independent builds and verification](../../docs/standalone.md) for the current source sets and reruns.

This record is generated from source-bound executable, log and coverage manifests. A changed input, missing campaign, unexpected fatal or empty checker invalidates it. The source hashes identify the measured files; the base revision is not a claim that an uncommitted snapshot was already published.

**Result:** 56 declared runs accepted; UVM ordinary covergroup bins **54/57**. These are explicit environment goals, not a percentage of processor correctness. Formal, ISA-certification and physical implementation closure are not claimed.

## Executed campaigns

| Run | Result | Observed checks and work |
|---|---|---|
| `fast-seed-1-delay-0` | pass | stage=10, tests=14, events=1372, bus_checks=788, seed=1, max_delay=0, cycles=11610, out_of_order=638, recoveries=38, max_occupancy=8 |
| `fast-seed-1-delay-7` | pass | stage=10, tests=14, events=1372, bus_checks=788, seed=1, max_delay=7, cycles=12957, out_of_order=638, recoveries=38, max_occupancy=8 |
| `fast-seed-42-delay-7` | pass | stage=10, tests=14, events=1372, bus_checks=788, seed=42, max_delay=7, cycles=12868, out_of_order=638, recoveries=38, max_occupancy=8 |
| `fast-seed-20261205-delay-31` | pass | stage=10, tests=14, events=1372, bus_checks=788, seed=20261205, max_delay=31, cycles=20883, out_of_order=517, recoveries=38, max_occupancy=8 |
| `inherited-seed-1-delay-0` | pass | stage=10, tests=23, events=2841, bus_checks=2680, seed=1, max_delay=0 |
| `inherited-seed-1-delay-7` | pass | stage=10, tests=23, events=2841, bus_checks=2680, seed=1, max_delay=7 |
| `inherited-seed-42-delay-7` | pass | stage=10, tests=23, events=2841, bus_checks=2680, seed=42, max_delay=7 |
| `inherited-seed-20261205-delay-31` | pass | stage=10, tests=23, events=2841, bus_checks=2676, seed=20261205, max_delay=31 |
| `smp-seed-1-delay-0` | pass | stage=10, programs=1, events=335, hart0=168, hart1=167, checks=2807419, memory_events=77, coherence_events=345, atomics=32, interventions=17, invalidations=18, interrupts=1, user_ecalls=3, sfences=2, ifences=2, ptw_requests=50, external_requests=162, cycles=5159 |
| `smp-seed-1-delay-7` | pass | stage=10, programs=1, events=335, hart0=168, hart1=167, checks=3152859, memory_events=77, coherence_events=345, atomics=32, interventions=17, invalidations=18, interrupts=1, user_ecalls=3, sfences=2, ifences=2, ptw_requests=50, external_requests=162, cycles=5794 |
| `smp-seed-42-delay-7` | pass | stage=10, programs=1, events=335, hart0=168, hart1=167, checks=3153403, memory_events=77, coherence_events=345, atomics=32, interventions=17, invalidations=18, interrupts=1, user_ecalls=3, sfences=2, ifences=2, ptw_requests=50, external_requests=162, cycles=5795 |
| `smp-seed-20261205-delay-31` | pass | stage=10, programs=1, events=335, hart0=168, hart1=167, checks=4325723, memory_events=77, coherence_events=345, atomics=32, interventions=17, invalidations=18, interrupts=1, user_ecalls=3, sfences=2, ifences=2, ptw_requests=50, external_requests=162, cycles=7950 |
| `unit-seed-1` | pass | seed=1, entries=8, integer_regs=36, fp_regs=36, checks=1379530, cycles=5998, allocations=809, issues=769, completions=730, retired=710, traps=12, recoveries=30, killed=87, stale=34, dual_dispatch=211, dual_retire=192, integer_allocations=512, fp_allocations=213, integer_exhaustion=2396, fp_exhaustion=735, old_sources=335, held=1718, result_conflicts=31, serial=37, resets=8, snapshot_reuse=2, late_reuse=5, nested_recoveries=8, full_queue=1, scenarios=4095 |
| `unit-seed-42` | pass | seed=42, entries=8, integer_regs=36, fp_regs=36, checks=1459324, cycles=6328, allocations=809, issues=770, completions=728, retired=710, traps=12, recoveries=30, killed=87, stale=37, dual_dispatch=228, dual_retire=194, integer_allocations=466, fp_allocations=259, integer_exhaustion=2179, fp_exhaustion=1493, old_sources=356, held=2106, result_conflicts=50, serial=37, resets=8, snapshot_reuse=2, late_reuse=5, nested_recoveries=8, full_queue=1, scenarios=4095 |
| `unit-seed-257` | pass | seed=257, entries=8, integer_regs=36, fp_regs=36, checks=1384228, cycles=6026, allocations=809, issues=767, completions=727, retired=710, traps=12, recoveries=30, killed=87, stale=35, dual_dispatch=205, dual_retire=183, integer_allocations=520, fp_allocations=205, integer_exhaustion=2345, fp_exhaustion=853, old_sources=346, held=1709, result_conflicts=44, serial=37, resets=8, snapshot_reuse=2, late_reuse=4, nested_recoveries=8, full_queue=1, scenarios=4095 |
| `execution-seed-1` | pass | operations=3555, illegal=3, holds=10686, resets=17, busy_cycles=177760, request_blocks=69, seed=1 |
| `execution-seed-42` | pass | operations=3555, illegal=3, holds=10743, resets=17, busy_cycles=177760, request_blocks=69, seed=42 |
| `unit-small-seed-1` | pass | seed=1, entries=8, integer_regs=33, fp_regs=33, checks=1802506, cycles=8489, allocations=800, issues=773, completions=747, retired=741, traps=12, recoveries=30, killed=50, stale=22, dual_dispatch=84, dual_retire=69, integer_allocations=502, fp_allocations=214, integer_exhaustion=6324, fp_exhaustion=3362, old_sources=322, held=340, result_conflicts=9, serial=37, resets=8, snapshot_reuse=2, late_reuse=14, nested_recoveries=8, full_queue=1, scenarios=4095 |
| `unit-small-seed-42` | pass | seed=42, entries=8, integer_regs=33, fp_regs=33, checks=1818607, cycles=8564, allocations=800, issues=772, completions=746, retired=740, traps=12, recoveries=30, killed=51, stale=22, dual_dispatch=84, dual_retire=67, integer_allocations=488, fp_allocations=228, integer_exhaustion=6385, fp_exhaustion=3523, old_sources=320, held=297, result_conflicts=4, serial=37, resets=8, snapshot_reuse=2, late_reuse=15, nested_recoveries=8, full_queue=1, scenarios=4095 |
| `unit-small-seed-257` | pass | seed=257, entries=8, integer_regs=33, fp_regs=33, checks=1802329, cycles=8489, allocations=800, issues=773, completions=746, retired=740, traps=12, recoveries=30, killed=51, stale=23, dual_dispatch=84, dual_retire=68, integer_allocations=496, fp_allocations=220, integer_exhaustion=6276, fp_exhaustion=3358, old_sources=301, held=324, result_conflicts=8, serial=37, resets=8, snapshot_reuse=2, late_reuse=15, nested_recoveries=8, full_queue=1, scenarios=4095 |
| `smoke-seed-1` | pass | completed_cases=2, compared_events=82, bus_checks=54, reset_epochs=0, word_events=0, fp_events=0, allocations=82, issue_checks=140, dependency_checks=14, completed_results=82, stale_results=0, recoveries=0, dual_retire=28, cycles=782, max_occupancy=4, result_conflicts=30, authorized_effects=2, uncached_effects=0, direct_writes=0 |
| `smoke-seed-42` | pass | completed_cases=2, compared_events=82, bus_checks=54, reset_epochs=0, word_events=0, fp_events=0, allocations=82, issue_checks=140, dependency_checks=14, completed_results=82, stale_results=0, recoveries=0, dual_retire=29, cycles=1150, max_occupancy=4, result_conflicts=30, authorized_effects=2, uncached_effects=0, direct_writes=0 |
| `integer-seed-1` | pass | completed_cases=4, compared_events=1568, bus_checks=864, reset_epochs=0, word_events=520, fp_events=0, allocations=1568, issue_checks=2680, dependency_checks=460, completed_results=1568, stale_results=0, recoveries=0, dual_retire=490, cycles=30298, max_occupancy=8, result_conflicts=294, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `integer-seed-42` | pass | completed_cases=4, compared_events=1568, bus_checks=864, reset_epochs=0, word_events=520, fp_events=0, allocations=1568, issue_checks=2680, dependency_checks=460, completed_results=1568, stale_results=0, recoveries=0, dual_retire=498, cycles=31073, max_occupancy=8, result_conflicts=293, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `atomic-seed-1` | pass | completed_cases=4, compared_events=392, bus_checks=564, reset_epochs=0, word_events=0, fp_events=0, allocations=392, issue_checks=520, dependency_checks=152, completed_results=392, stale_results=0, recoveries=0, dual_retire=0, cycles=6298, max_occupancy=8, result_conflicts=0, authorized_effects=192, uncached_effects=0, direct_writes=0 |
| `atomic-seed-42` | pass | completed_cases=4, compared_events=392, bus_checks=564, reset_epochs=0, word_events=0, fp_events=0, allocations=392, issue_checks=520, dependency_checks=152, completed_results=392, stale_results=0, recoveries=0, dual_retire=0, cycles=7152, max_occupancy=8, result_conflicts=0, authorized_effects=192, uncached_effects=0, direct_writes=0 |
| `compressed-seed-1` | pass | completed_cases=4, compared_events=132, bus_checks=108, reset_epochs=0, word_events=0, fp_events=12, allocations=132, issue_checks=156, dependency_checks=72, completed_results=132, stale_results=0, recoveries=0, dual_retire=28, cycles=1501, max_occupancy=8, result_conflicts=0, authorized_effects=16, uncached_effects=0, direct_writes=0 |
| `compressed-seed-42` | pass | completed_cases=4, compared_events=132, bus_checks=108, reset_epochs=0, word_events=0, fp_events=12, allocations=132, issue_checks=156, dependency_checks=72, completed_results=132, stale_results=0, recoveries=0, dual_retire=28, cycles=1722, max_occupancy=8, result_conflicts=0, authorized_effects=16, uncached_effects=0, direct_writes=0 |
| `fp-seed-1` | pass | completed_cases=5, compared_events=1315, bus_checks=1580, reset_epochs=0, word_events=0, fp_events=675, allocations=1315, issue_checks=1405, dependency_checks=160, completed_results=1315, stale_results=0, recoveries=0, dual_retire=6, cycles=22874, max_occupancy=5, result_conflicts=0, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `fp-seed-42` | pass | completed_cases=5, compared_events=1315, bus_checks=1580, reset_epochs=0, word_events=0, fp_events=675, allocations=1315, issue_checks=1405, dependency_checks=160, completed_results=1315, stale_results=0, recoveries=0, dual_retire=5, cycles=30350, max_occupancy=5, result_conflicts=0, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `csr-seed-1` | pass | completed_cases=4, compared_events=108, bus_checks=108, reset_epochs=0, word_events=0, fp_events=0, allocations=108, issue_checks=84, dependency_checks=16, completed_results=108, stale_results=0, recoveries=0, dual_retire=0, cycles=1832, max_occupancy=2, result_conflicts=0, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `csr-seed-42` | pass | completed_cases=4, compared_events=108, bus_checks=108, reset_epochs=0, word_events=0, fp_events=0, allocations=108, issue_checks=84, dependency_checks=16, completed_results=108, stale_results=0, recoveries=0, dual_retire=0, cycles=2054, max_occupancy=2, result_conflicts=0, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `memory-seed-1` | pass | completed_cases=4, compared_events=640, bus_checks=952, reset_epochs=0, word_events=0, fp_events=0, allocations=640, issue_checks=836, dependency_checks=204, completed_results=640, stale_results=0, recoveries=0, dual_retire=0, cycles=11461, max_occupancy=8, result_conflicts=0, authorized_effects=208, uncached_effects=0, direct_writes=0 |
| `memory-seed-42` | pass | completed_cases=4, compared_events=640, bus_checks=952, reset_epochs=0, word_events=0, fp_events=0, allocations=640, issue_checks=836, dependency_checks=204, completed_results=640, stale_results=0, recoveries=0, dual_retire=0, cycles=13472, max_occupancy=8, result_conflicts=0, authorized_effects=208, uncached_effects=0, direct_writes=0 |
| `fault-seed-1` | pass | completed_cases=6, compared_events=24, bus_checks=26, reset_epochs=0, word_events=0, fp_events=0, allocations=26, issue_checks=16, dependency_checks=9, completed_results=22, stale_results=0, recoveries=0, dual_retire=0, cycles=369, max_occupancy=3, result_conflicts=0, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `fault-seed-42` | pass | completed_cases=6, compared_events=24, bus_checks=26, reset_epochs=0, word_events=0, fp_events=0, allocations=26, issue_checks=16, dependency_checks=9, completed_results=22, stale_results=0, recoveries=0, dual_retire=0, cycles=455, max_occupancy=3, result_conflicts=0, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `reset-seed-1` | pass | completed_cases=3, compared_events=264, bus_checks=135, reset_epochs=3, word_events=0, fp_events=0, allocations=270, issue_checks=369, dependency_checks=118, completed_results=267, stale_results=0, recoveries=0, dual_retire=91, cycles=3840, max_occupancy=8, result_conflicts=44, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `reset-seed-42` | pass | completed_cases=3, compared_events=264, bus_checks=135, reset_epochs=3, word_events=0, fp_events=0, allocations=270, issue_checks=369, dependency_checks=117, completed_results=267, stale_results=0, recoveries=0, dual_retire=88, cycles=3854, max_occupancy=8, result_conflicts=44, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `versions-seed-1` | pass | completed_cases=2, compared_events=176, bus_checks=88, reset_epochs=0, word_events=0, fp_events=0, allocations=176, issue_checks=244, dependency_checks=143, completed_results=176, stale_results=0, recoveries=0, dual_retire=72, cycles=1678, max_occupancy=8, result_conflicts=9, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `versions-seed-42` | pass | completed_cases=2, compared_events=176, bus_checks=88, reset_epochs=0, word_events=0, fp_events=0, allocations=176, issue_checks=244, dependency_checks=115, completed_results=176, stale_results=0, recoveries=0, dual_retire=66, cycles=2095, max_occupancy=8, result_conflicts=20, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `recovery-seed-1` | pass | completed_cases=2, compared_events=96, bus_checks=142, reset_epochs=0, word_events=0, fp_events=0, allocations=179, issue_checks=206, dependency_checks=32, completed_results=144, stale_results=12, recoveries=16, dual_retire=5, cycles=1978, max_occupancy=8, result_conflicts=18, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `recovery-seed-42` | pass | completed_cases=2, compared_events=96, bus_checks=126, reset_epochs=0, word_events=0, fp_events=0, allocations=158, issue_checks=189, dependency_checks=32, completed_results=129, stale_results=11, recoveries=16, dual_retire=7, cycles=2253, max_occupancy=8, result_conflicts=11, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `pressure-seed-1` | pass | completed_cases=2, compared_events=360, bus_checks=180, reset_epochs=0, word_events=0, fp_events=0, allocations=360, issue_checks=388, dependency_checks=2, completed_results=360, stale_results=0, recoveries=0, dual_retire=109, cycles=2623, max_occupancy=8, result_conflicts=157, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `pressure-seed-42` | pass | completed_cases=2, compared_events=360, bus_checks=180, reset_epochs=0, word_events=0, fp_events=0, allocations=360, issue_checks=388, dependency_checks=2, completed_results=360, stale_results=0, recoveries=0, dual_retire=92, cycles=3818, max_occupancy=8, result_conflicts=159, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `fp_versions-seed-1` | pass | completed_cases=2, compared_events=182, bus_checks=100, reset_epochs=0, word_events=0, fp_events=96, allocations=182, issue_checks=226, dependency_checks=46, completed_results=182, stale_results=0, recoveries=0, dual_retire=13, cycles=1475, max_occupancy=5, result_conflicts=0, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `fp_versions-seed-42` | pass | completed_cases=2, compared_events=182, bus_checks=100, reset_epochs=0, word_events=0, fp_events=96, allocations=182, issue_checks=226, dependency_checks=46, completed_results=182, stale_results=0, recoveries=0, dual_retire=9, cycles=2283, max_occupancy=5, result_conflicts=0, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `serial-seed-1` | pass | completed_cases=2, compared_events=342, bus_checks=246, reset_epochs=0, word_events=0, fp_events=0, allocations=342, issue_checks=432, dependency_checks=72, completed_results=342, stale_results=0, recoveries=0, dual_retire=98, cycles=3790, max_occupancy=8, result_conflicts=66, authorized_effects=34, uncached_effects=2, direct_writes=2 |
| `serial-seed-42` | pass | completed_cases=2, compared_events=342, bus_checks=246, reset_epochs=0, word_events=0, fp_events=0, allocations=342, issue_checks=432, dependency_checks=60, completed_results=342, stale_results=0, recoveries=0, dual_retire=93, cycles=5492, max_occupancy=8, result_conflicts=82, authorized_effects=34, uncached_effects=2, direct_writes=2 |
| `precise-seed-1` | pass | completed_cases=2, compared_events=12, bus_checks=12, reset_epochs=0, word_events=0, fp_events=0, allocations=20, issue_checks=16, dependency_checks=2, completed_results=16, stale_results=0, recoveries=0, dual_retire=2, cycles=275, max_occupancy=6, result_conflicts=4, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `precise-seed-42` | pass | completed_cases=2, compared_events=12, bus_checks=12, reset_epochs=0, word_events=0, fp_events=0, allocations=20, issue_checks=16, dependency_checks=2, completed_results=16, stale_results=0, recoveries=0, dual_retire=2, cycles=336, max_occupancy=6, result_conflicts=4, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `straddle-seed-1` | pass | completed_cases=2, compared_events=212, bus_checks=82, reset_epochs=0, word_events=0, fp_events=0, allocations=212, issue_checks=220, dependency_checks=0, completed_results=212, stale_results=0, recoveries=0, dual_retire=69, cycles=1372, max_occupancy=8, result_conflicts=65, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `straddle-seed-42` | pass | completed_cases=2, compared_events=212, bus_checks=82, reset_epochs=0, word_events=0, fp_events=0, allocations=212, issue_checks=220, dependency_checks=0, completed_results=212, stale_results=0, recoveries=0, dual_retire=71, cycles=1967, max_occupancy=8, result_conflicts=68, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `arch-checker-negative` | expected failure | expected_fatal=CPU10_ARCH_VALUE, fatal_records=1 |
| `source-checker-negative` | expected failure | expected_fatal=CPU10_SOURCE_VALUE, fatal_records=1 |
| `lifetime-unit-checker-negative` | expected failure | expected_fatal=CPU10_LIFETIME, fatal_records=1 |
| `recovery-leak-unit-checker-negative` | expected failure | expected_fatal=CPU10_RECOVERY_LEAK, fatal_records=1 |

## Functional coverage

Ordinary bins: 54/57. Ignored bins: 0; illegal bins: 4 (zero hits required). Only positive UVM runs contribute.

Unhit ordinary goals remain open:

- `cores/cpu08/verification/uvm/cpu08_uvm_pkg.sv::cpu08_uvm_pkg::cpu08_coverage::retire_cg.floating_flags.divide_zero`
- `cores/cpu08/verification/uvm/cpu08_uvm_pkg.sv::cpu08_uvm_pkg::cpu08_coverage::retire_cg.floating_flags.invalid`
- `cores/cpu08/verification/uvm/cpu08_uvm_pkg.sv::cpu08_uvm_pkg::cpu08_coverage::retire_cg.floating_flags.overflow`

## Scope and remaining obligations

- Educational implementation: eight-entry scheduling window, two ALU ports, one genuinely iterative MDU, one FP port, one fair shared result bus. No ASIC frequency, area, power or commercial performance claim.
- Memory, atomic, CSR and MMIO service is restricted to the oldest instruction. This stage has no speculative load-store queue or memory-dependence predictor.
- The complete inherited RV64IMAFDC privilege/translation and coherent two-hart demonstrations are regression gates; Linux userspace boot, external RISC-V certification and formal closure have not been demonstrated.
- The independent FP arithmetic oracle uses the pinned bounded golden corpus, not a universal IEEE model. Shared execution RTL remains SystemVerilog.
- Backend unit tests use synthetic execution payloads to isolate ownership, forwarding and recovery. Full-core retirement tests independently decode and execute actual program bytes.
- Functional covergroups describe explicit environment goals; uncovered bins and unspecified crosses remain open. Passing these goals does not prove all timing interleavings.
- Reset is a joint cold reset of cores, functional units and external memory ownership. External standalone flush is permitted only without an accepted unretired serial side effect.

## Reproduce

```sh
make regress CPU=10
make coverage CPU=10
make report CPU=10
```

See [implementation contract](verification/contract.md), [executable mapping](verification/tests.md), [machine-readable evidence](verification/evidence/summary.json) and the [stage graduation plan](verification.md).
