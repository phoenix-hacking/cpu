# CPU8 executed verification

> This record describes the earlier implementation. See [independent builds and verification](../../docs/standalone.md) for the current source sets and reruns.

This record is generated from source-bound executable, log and coverage manifests. A changed input, missing campaign, unexpected fatal or empty checker invalidates it. The source hashes identify the measured files; the base revision is not a claim that an uncommitted snapshot was already published.

**Result:** 50 declared runs accepted; UVM ordinary covergroup bins **54/57**. These are explicit environment goals, not a percentage of processor correctness. Formal, ISA-certification and physical implementation closure are not claimed.

## Executed campaigns

| Run | Result | Observed checks and work |
|---|---|---|
| `fast-seed-1-delay-0` | pass | stage=8, tests=14, events=1372, bus_checks=788, seed=1, max_delay=0, cycles=11628, out_of_order=634, recoveries=38, max_occupancy=8 |
| `fast-seed-1-delay-7` | pass | stage=8, tests=14, events=1372, bus_checks=788, seed=1, max_delay=7, cycles=12985, out_of_order=646, recoveries=38, max_occupancy=8 |
| `fast-seed-42-delay-7` | pass | stage=8, tests=14, events=1372, bus_checks=788, seed=42, max_delay=7, cycles=12841, out_of_order=641, recoveries=38, max_occupancy=8 |
| `fast-seed-20261205-delay-31` | pass | stage=8, tests=14, events=1372, bus_checks=788, seed=20261205, max_delay=31, cycles=20759, out_of_order=511, recoveries=38, max_occupancy=8 |
| `inherited-seed-1-delay-0` | pass | stage=8, tests=23, events=2841, bus_checks=2700, seed=1, max_delay=0 |
| `inherited-seed-1-delay-7` | pass | stage=8, tests=23, events=2841, bus_checks=2700, seed=1, max_delay=7 |
| `inherited-seed-42-delay-7` | pass | stage=8, tests=23, events=2841, bus_checks=2700, seed=42, max_delay=7 |
| `inherited-seed-20261205-delay-31` | pass | stage=8, tests=23, events=2841, bus_checks=2700, seed=20261205, max_delay=31 |
| `smp-seed-1-delay-0` | pass | stage=8, programs=1, events=333, hart0=166, hart1=167, checks=2764433, memory_events=76, coherence_events=340, atomics=32, interventions=17, invalidations=17, interrupts=1, user_ecalls=3, sfences=2, ifences=2, ptw_requests=50, external_requests=162, cycles=5080 |
| `smp-seed-1-delay-7` | pass | stage=8, programs=1, events=333, hart0=166, hart1=167, checks=3113681, memory_events=76, coherence_events=340, atomics=32, interventions=17, invalidations=17, interrupts=1, user_ecalls=3, sfences=2, ifences=2, ptw_requests=50, external_requests=162, cycles=5722 |
| `smp-seed-42-delay-7` | pass | stage=8, programs=1, events=333, hart0=166, hart1=167, checks=3114225, memory_events=76, coherence_events=340, atomics=32, interventions=17, invalidations=17, interrupts=1, user_ecalls=3, sfences=2, ifences=2, ptw_requests=50, external_requests=162, cycles=5723 |
| `smp-seed-20261205-delay-31` | pass | stage=8, programs=1, events=333, hart0=166, hart1=167, checks=4325713, memory_events=76, coherence_events=340, atomics=32, interventions=17, invalidations=17, interrupts=1, user_ecalls=3, sfences=2, ifences=2, ptw_requests=50, external_requests=162, cycles=7950 |
| `unit-seed-1` | pass | checks=55117, phases=12, allocations=122, issues=119, completions=117, retirements=118, out_of_order=34, dependencies=91, waw_waits=81, full_waits=1326, conflicts=5, stale=1, redirects=1, traps=1, serial=1, resets=1, held=46, seed=1 |
| `unit-seed-42` | pass | checks=55373, phases=12, allocations=122, issues=119, completions=117, retirements=118, out_of_order=33, dependencies=91, waw_waits=81, full_waits=1330, conflicts=3, stale=1, redirects=1, traps=1, serial=1, resets=1, held=61, seed=42 |
| `execution-seed-1` | pass | operations=3555, illegal=3, holds=10686, resets=17, busy_cycles=177760, request_blocks=69, seed=1 |
| `execution-seed-42` | pass | operations=3555, illegal=3, holds=10743, resets=17, busy_cycles=177760, request_blocks=69, seed=42 |
| `smoke-seed-1` | pass | completed_cases=2, compared_events=82, bus_checks=54, reset_epochs=0, word_events=0, fp_events=0, allocations=82, issue_checks=140, dependency_checks=14, completed_results=82, stale_results=0, recoveries=0, dual_retire=28, cycles=781, max_occupancy=4, result_conflicts=30, authorized_effects=2, uncached_effects=0, direct_writes=0 |
| `smoke-seed-42` | pass | completed_cases=2, compared_events=82, bus_checks=54, reset_epochs=0, word_events=0, fp_events=0, allocations=82, issue_checks=140, dependency_checks=14, completed_results=82, stale_results=0, recoveries=0, dual_retire=29, cycles=1149, max_occupancy=4, result_conflicts=30, authorized_effects=2, uncached_effects=0, direct_writes=0 |
| `integer-seed-1` | pass | completed_cases=4, compared_events=1568, bus_checks=864, reset_epochs=0, word_events=520, fp_events=0, allocations=1568, issue_checks=2680, dependency_checks=452, completed_results=1568, stale_results=0, recoveries=0, dual_retire=518, cycles=30175, max_occupancy=8, result_conflicts=291, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `integer-seed-42` | pass | completed_cases=4, compared_events=1568, bus_checks=864, reset_epochs=0, word_events=520, fp_events=0, allocations=1568, issue_checks=2680, dependency_checks=452, completed_results=1568, stale_results=0, recoveries=0, dual_retire=523, cycles=30935, max_occupancy=8, result_conflicts=288, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `atomic-seed-1` | pass | completed_cases=4, compared_events=392, bus_checks=564, reset_epochs=0, word_events=0, fp_events=0, allocations=392, issue_checks=520, dependency_checks=148, completed_results=392, stale_results=0, recoveries=0, dual_retire=0, cycles=6381, max_occupancy=8, result_conflicts=0, authorized_effects=192, uncached_effects=0, direct_writes=0 |
| `atomic-seed-42` | pass | completed_cases=4, compared_events=392, bus_checks=564, reset_epochs=0, word_events=0, fp_events=0, allocations=392, issue_checks=520, dependency_checks=148, completed_results=392, stale_results=0, recoveries=0, dual_retire=0, cycles=7225, max_occupancy=8, result_conflicts=0, authorized_effects=192, uncached_effects=0, direct_writes=0 |
| `compressed-seed-1` | pass | completed_cases=4, compared_events=132, bus_checks=108, reset_epochs=0, word_events=0, fp_events=12, allocations=132, issue_checks=156, dependency_checks=28, completed_results=132, stale_results=0, recoveries=0, dual_retire=16, cycles=1581, max_occupancy=6, result_conflicts=12, authorized_effects=16, uncached_effects=0, direct_writes=0 |
| `compressed-seed-42` | pass | completed_cases=4, compared_events=132, bus_checks=108, reset_epochs=0, word_events=0, fp_events=12, allocations=132, issue_checks=156, dependency_checks=28, completed_results=132, stale_results=0, recoveries=0, dual_retire=16, cycles=1855, max_occupancy=6, result_conflicts=12, authorized_effects=16, uncached_effects=0, direct_writes=0 |
| `fp-seed-1` | pass | completed_cases=5, compared_events=1315, bus_checks=1580, reset_epochs=0, word_events=0, fp_events=675, allocations=1315, issue_checks=1405, dependency_checks=80, completed_results=1315, stale_results=0, recoveries=0, dual_retire=1, cycles=22909, max_occupancy=5, result_conflicts=0, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `fp-seed-42` | pass | completed_cases=5, compared_events=1315, bus_checks=1580, reset_epochs=0, word_events=0, fp_events=675, allocations=1315, issue_checks=1405, dependency_checks=80, completed_results=1315, stale_results=0, recoveries=0, dual_retire=1, cycles=30516, max_occupancy=5, result_conflicts=0, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `csr-seed-1` | pass | completed_cases=4, compared_events=108, bus_checks=108, reset_epochs=0, word_events=0, fp_events=0, allocations=108, issue_checks=84, dependency_checks=16, completed_results=108, stale_results=0, recoveries=0, dual_retire=0, cycles=1772, max_occupancy=2, result_conflicts=0, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `csr-seed-42` | pass | completed_cases=4, compared_events=108, bus_checks=108, reset_epochs=0, word_events=0, fp_events=0, allocations=108, issue_checks=84, dependency_checks=16, completed_results=108, stale_results=0, recoveries=0, dual_retire=0, cycles=1908, max_occupancy=2, result_conflicts=0, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `memory-seed-1` | pass | completed_cases=4, compared_events=640, bus_checks=952, reset_epochs=0, word_events=0, fp_events=0, allocations=640, issue_checks=836, dependency_checks=204, completed_results=640, stale_results=0, recoveries=0, dual_retire=0, cycles=11316, max_occupancy=8, result_conflicts=0, authorized_effects=208, uncached_effects=0, direct_writes=0 |
| `memory-seed-42` | pass | completed_cases=4, compared_events=640, bus_checks=952, reset_epochs=0, word_events=0, fp_events=0, allocations=640, issue_checks=836, dependency_checks=204, completed_results=640, stale_results=0, recoveries=0, dual_retire=0, cycles=13190, max_occupancy=8, result_conflicts=0, authorized_effects=208, uncached_effects=0, direct_writes=0 |
| `fault-seed-1` | pass | completed_cases=6, compared_events=24, bus_checks=26, reset_epochs=0, word_events=0, fp_events=0, allocations=26, issue_checks=16, dependency_checks=9, completed_results=22, stale_results=0, recoveries=0, dual_retire=0, cycles=369, max_occupancy=3, result_conflicts=0, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `fault-seed-42` | pass | completed_cases=6, compared_events=24, bus_checks=26, reset_epochs=0, word_events=0, fp_events=0, allocations=26, issue_checks=16, dependency_checks=9, completed_results=22, stale_results=0, recoveries=0, dual_retire=0, cycles=455, max_occupancy=3, result_conflicts=0, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `reset-seed-1` | pass | completed_cases=3, compared_events=264, bus_checks=135, reset_epochs=3, word_events=0, fp_events=0, allocations=270, issue_checks=369, dependency_checks=103, completed_results=267, stale_results=0, recoveries=0, dual_retire=67, cycles=3847, max_occupancy=6, result_conflicts=13, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `reset-seed-42` | pass | completed_cases=3, compared_events=264, bus_checks=135, reset_epochs=3, word_events=0, fp_events=0, allocations=270, issue_checks=369, dependency_checks=100, completed_results=267, stale_results=0, recoveries=0, dual_retire=70, cycles=3904, max_occupancy=6, result_conflicts=20, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `versions-seed-1` | pass | completed_cases=2, compared_events=176, bus_checks=88, reset_epochs=0, word_events=0, fp_events=0, allocations=176, issue_checks=244, dependency_checks=105, completed_results=176, stale_results=0, recoveries=0, dual_retire=53, cycles=1723, max_occupancy=6, result_conflicts=2, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `versions-seed-42` | pass | completed_cases=2, compared_events=176, bus_checks=88, reset_epochs=0, word_events=0, fp_events=0, allocations=176, issue_checks=244, dependency_checks=87, completed_results=176, stale_results=0, recoveries=0, dual_retire=47, cycles=2109, max_occupancy=6, result_conflicts=6, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `recovery-seed-1` | pass | completed_cases=2, compared_events=96, bus_checks=142, reset_epochs=0, word_events=0, fp_events=0, allocations=178, issue_checks=206, dependency_checks=32, completed_results=144, stale_results=12, recoveries=16, dual_retire=5, cycles=1977, max_occupancy=8, result_conflicts=16, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `recovery-seed-42` | pass | completed_cases=2, compared_events=96, bus_checks=127, reset_epochs=0, word_events=0, fp_events=0, allocations=157, issue_checks=190, dependency_checks=32, completed_results=130, stale_results=11, recoveries=16, dual_retire=4, cycles=2218, max_occupancy=8, result_conflicts=10, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `pressure-seed-1` | pass | completed_cases=2, compared_events=360, bus_checks=180, reset_epochs=0, word_events=0, fp_events=0, allocations=360, issue_checks=388, dependency_checks=2, completed_results=360, stale_results=0, recoveries=0, dual_retire=147, cycles=2623, max_occupancy=6, result_conflicts=128, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `pressure-seed-42` | pass | completed_cases=2, compared_events=360, bus_checks=180, reset_epochs=0, word_events=0, fp_events=0, allocations=360, issue_checks=388, dependency_checks=2, completed_results=360, stale_results=0, recoveries=0, dual_retire=107, cycles=3857, max_occupancy=6, result_conflicts=147, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `fp_versions-seed-1` | pass | completed_cases=2, compared_events=182, bus_checks=100, reset_epochs=0, word_events=0, fp_events=96, allocations=182, issue_checks=226, dependency_checks=40, completed_results=182, stale_results=0, recoveries=0, dual_retire=4, cycles=1474, max_occupancy=3, result_conflicts=0, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `fp_versions-seed-42` | pass | completed_cases=2, compared_events=182, bus_checks=100, reset_epochs=0, word_events=0, fp_events=96, allocations=182, issue_checks=226, dependency_checks=40, completed_results=182, stale_results=0, recoveries=0, dual_retire=8, cycles=2231, max_occupancy=3, result_conflicts=0, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `serial-seed-1` | pass | completed_cases=2, compared_events=342, bus_checks=246, reset_epochs=0, word_events=0, fp_events=0, allocations=342, issue_checks=432, dependency_checks=72, completed_results=342, stale_results=0, recoveries=0, dual_retire=98, cycles=3790, max_occupancy=8, result_conflicts=66, authorized_effects=34, uncached_effects=2, direct_writes=2 |
| `serial-seed-42` | pass | completed_cases=2, compared_events=342, bus_checks=246, reset_epochs=0, word_events=0, fp_events=0, allocations=342, issue_checks=432, dependency_checks=60, completed_results=342, stale_results=0, recoveries=0, dual_retire=93, cycles=5465, max_occupancy=8, result_conflicts=82, authorized_effects=34, uncached_effects=2, direct_writes=2 |
| `precise-seed-1` | pass | completed_cases=2, compared_events=12, bus_checks=12, reset_epochs=0, word_events=0, fp_events=0, allocations=20, issue_checks=16, dependency_checks=2, completed_results=16, stale_results=0, recoveries=0, dual_retire=2, cycles=275, max_occupancy=6, result_conflicts=4, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `precise-seed-42` | pass | completed_cases=2, compared_events=12, bus_checks=12, reset_epochs=0, word_events=0, fp_events=0, allocations=20, issue_checks=16, dependency_checks=2, completed_results=16, stale_results=0, recoveries=0, dual_retire=2, cycles=334, max_occupancy=6, result_conflicts=4, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `straddle-seed-1` | pass | completed_cases=2, compared_events=212, bus_checks=82, reset_epochs=0, word_events=0, fp_events=0, allocations=212, issue_checks=220, dependency_checks=0, completed_results=212, stale_results=0, recoveries=0, dual_retire=73, cycles=1370, max_occupancy=8, result_conflicts=64, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `straddle-seed-42` | pass | completed_cases=2, compared_events=212, bus_checks=82, reset_epochs=0, word_events=0, fp_events=0, allocations=212, issue_checks=220, dependency_checks=0, completed_results=212, stale_results=0, recoveries=0, dual_retire=72, cycles=1965, max_occupancy=8, result_conflicts=68, authorized_effects=0, uncached_effects=0, direct_writes=0 |
| `arch-checker-negative` | expected failure | expected_fatal=CPU08_ARCH_VALUE, fatal_records=1 |
| `source-checker-negative` | expected failure | expected_fatal=CPU08_SOURCE_VALUE, fatal_records=1 |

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
make regress CPU=8
make coverage CPU=8
make report CPU=8
```

See [implementation contract](verification/contract.md), [executable mapping](verification/tests.md), [machine-readable evidence](verification/evidence/summary.json) and the [stage graduation plan](verification.md).
