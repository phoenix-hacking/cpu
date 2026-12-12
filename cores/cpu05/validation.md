# CPU5 executed verification

> This record describes the earlier implementation. See [independent builds and verification](../../docs/standalone.md) for the current source sets and reruns.

This record is generated from source-bound executable, log and coverage manifests. A changed input, missing campaign, unexpected fatal or empty checker invalidates it. The source hashes identify the measured files; the base revision is not a claim that an uncommitted snapshot was already published.

**Result:** 30 declared runs accepted; UVM ordinary covergroup bins **26/30**. These are explicit environment goals, not a percentage of processor correctness. Formal, ISA-certification and physical implementation closure are not claimed.

## Executed campaigns

| Run | Result | Observed checks and work |
|---|---|---|
| `fast-seed-1` | pass | tests=23, events=2841, bus_checks=2708, seed=1, max_delay=7 |
| `fast-seed-42` | pass | tests=23, events=2841, bus_checks=2708, seed=42, max_delay=7 |
| `fast-no-stalls` | pass | tests=23, events=2841, bus_checks=2708, seed=1, max_delay=0 |
| `fast-long-delay` | pass | tests=23, events=2841, bus_checks=2708, seed=20261205, max_delay=31 |
| `arch` | pass | checks=66155, integer=525, compressed=65551, compressed_legal=46743, csr=41, pmp=11, translation=27, walks=20, hits=4, restarts=1, memory_reads=53 |
| `fp` | pass | vectors=17856, files=36, directed_checks=34 |
| `l2` | pass | checks=896, transactions=90, amo=18, sc_success=2, sc_failure=3, errors=3, external_requests=31, hits=75, misses=9, writebacks=5 |
| `soc-seed-1-delay-7` | pass | seed=1, max_delay=7, events=233, checks=1194, traps=4, interrupts=1, uart_bytes=8, wait_cycles=1133, held_cycles=116, walks=76, cache_hits=88, cache_misses=132, writebacks=20, rx_bytes=2, rx_held_cycles=306, device_operations=44, device_reads=22, device_writes=22, plic_claims=3, plic_completions=3, pending_reads=5, s_irq_rises=2, m_irq_rises=1 |
| `soc-seed-37-delay-31` | pass | seed=37, max_delay=31, events=233, checks=1194, traps=4, interrupts=1, uart_bytes=8, wait_cycles=1227, held_cycles=95, walks=76, cache_hits=88, cache_misses=132, writebacks=20, rx_bytes=2, rx_held_cycles=552, device_operations=44, device_reads=22, device_writes=22, plic_claims=3, plic_completions=3, pending_reads=5, s_irq_rises=2, m_irq_rises=1 |
| `soc-seed-257-delay-0` | pass | seed=257, max_delay=0, events=233, checks=1194, traps=4, interrupts=1, uart_bytes=8, wait_cycles=1089, held_cycles=113, walks=76, cache_hits=88, cache_misses=132, writebacks=20, rx_bytes=2, rx_held_cycles=231, device_operations=44, device_reads=22, device_writes=22, plic_claims=3, plic_completions=3, pending_reads=5, s_irq_rises=2, m_irq_rises=1 |
| `cpu05_smoke_test-seed-1` | pass | completed_cases=2, compared_events=82, bus_checks=54, reset_epochs=0, word_events=0, fp_events=0 |
| `cpu05_smoke_test-seed-42` | pass | completed_cases=2, compared_events=82, bus_checks=54, reset_epochs=0, word_events=0, fp_events=0 |
| `cpu05_integer_test-seed-1` | pass | completed_cases=4, compared_events=1568, bus_checks=864, reset_epochs=0, word_events=520, fp_events=0 |
| `cpu05_integer_test-seed-42` | pass | completed_cases=4, compared_events=1568, bus_checks=864, reset_epochs=0, word_events=520, fp_events=0 |
| `cpu05_atomic_test-seed-1` | pass | completed_cases=4, compared_events=392, bus_checks=564, reset_epochs=0, word_events=0, fp_events=0 |
| `cpu05_atomic_test-seed-42` | pass | completed_cases=4, compared_events=392, bus_checks=564, reset_epochs=0, word_events=0, fp_events=0 |
| `cpu05_compressed_test-seed-1` | pass | completed_cases=4, compared_events=132, bus_checks=120, reset_epochs=0, word_events=0, fp_events=12 |
| `cpu05_compressed_test-seed-42` | pass | completed_cases=4, compared_events=132, bus_checks=120, reset_epochs=0, word_events=0, fp_events=12 |
| `cpu05_fp_test-seed-1` | pass | completed_cases=5, compared_events=1315, bus_checks=1580, reset_epochs=0, word_events=0, fp_events=675 |
| `cpu05_fp_test-seed-42` | pass | completed_cases=5, compared_events=1315, bus_checks=1580, reset_epochs=0, word_events=0, fp_events=675 |
| `cpu05_csr_test-seed-1` | pass | completed_cases=4, compared_events=108, bus_checks=108, reset_epochs=0, word_events=0, fp_events=0 |
| `cpu05_csr_test-seed-42` | pass | completed_cases=4, compared_events=108, bus_checks=108, reset_epochs=0, word_events=0, fp_events=0 |
| `cpu05_memory_test-seed-1` | pass | completed_cases=4, compared_events=640, bus_checks=952, reset_epochs=0, word_events=0, fp_events=0 |
| `cpu05_memory_test-seed-42` | pass | completed_cases=4, compared_events=640, bus_checks=952, reset_epochs=0, word_events=0, fp_events=0 |
| `cpu05_fault_test-seed-1` | pass | completed_cases=6, compared_events=24, bus_checks=24, reset_epochs=0, word_events=0, fp_events=0 |
| `cpu05_fault_test-seed-42` | pass | completed_cases=6, compared_events=24, bus_checks=24, reset_epochs=0, word_events=0, fp_events=0 |
| `cpu05_reset_test-seed-1` | pass | completed_cases=3, compared_events=480, bus_checks=714, reset_epochs=3, word_events=0, fp_events=0 |
| `cpu05_reset_test-seed-42` | pass | completed_cases=3, compared_events=481, bus_checks=715, reset_epochs=3, word_events=0, fp_events=0 |
| `cpu05_word_mutation_test-seed-1` | expected failure | expected_fatal=CPU05_WORD_EXT, fatal_records=1 |
| `cpu05_fp_round_mutation_test-seed-1` | expected failure | expected_fatal=CPU05_FP_ROUND, fatal_records=1 |

## Functional coverage

Ordinary bins: 26/30. Ignored bins: 0; illegal bins: 0 (zero hits required). Only positive UVM runs contribute.

Unhit ordinary goals remain open:

- `cores/cpu05/verification/uvm/cpu05_uvm_pkg.sv::cpu05_uvm_pkg::cpu05_coverage::retire_cg.floating_flags.divide_zero`
- `cores/cpu05/verification/uvm/cpu05_uvm_pkg.sv::cpu05_uvm_pkg::cpu05_coverage::retire_cg.floating_flags.invalid`
- `cores/cpu05/verification/uvm/cpu05_uvm_pkg.sv::cpu05_uvm_pkg::cpu05_coverage::retire_cg.floating_flags.overflow`
- `cores/cpu05/verification/uvm/cpu05_uvm_pkg.sv::cpu05_uvm_pkg::cpu05_coverage::retire_cg.operation.control`

## Scope and remaining obligations

- The RV64 engine deliberately serializes architectural execution. The bit-vector F/D unit is an educational combinational implementation; no area, frequency or FPU-throughput claim is made.
- The independent FP arithmetic oracle is a pinned 17,856-case Berkeley TestFloat/SoftFloat corpus. Unlisted arithmetic inputs fail closed in the core reference; it is not an unrestricted FP ISA simulator.
- The platform campaign executes the included M/S/U firmware, Sv39 isolation and traps, WFI/timer and console signatures. A complete Linux userspace boot and SBI qualification require their own reproducible evidence.
- Sv39 uses software-managed A/D faults and conservative global SFENCE.VMA invalidation. Reset is joint cold reset; surviving external transactions across core-only reset are outside the contract.
- Passing directed and constrained-random tests does not establish ISA certification, exhaustive functional crosses, formal liveness, CDC/RDC or physical timing closure.

## Reproduce

```sh
make regress CPU=5
make coverage CPU=5
make report CPU=5
```

See [implementation contract](verification/contract.md), [executable mapping](verification/tests.md), [machine-readable evidence](verification/evidence/summary.json) and the [stage graduation plan](verification.md).
