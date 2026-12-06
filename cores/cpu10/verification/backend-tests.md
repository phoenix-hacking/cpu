# CPU10 backend verification

The executable unit campaign is [cpu10_backend_tb.sv](../tb/cpu10_backend_tb.sv). It checks physical-value lifetime and scheduling independently of instruction decoding. The normal `unit` configuration uses eight ROB entries, 36 integer physical registers and 36 FP physical registers. The [unit-small wrapper](../tb/cpu10_backend_small_tb.sv) retains eight ROB entries and reduces both PRFs to 33.

Processor-level verification additionally exercises actual instruction encodings, integer/FP execution, memory, CSR, privilege, translation and multicore behavior. The backend unit campaign does not substitute for those suites. See the [stage plan](../verification.md) and shared [verification policy](../../../docs/verification.md).

## Independent model and observation boundary

The SV testbench records every observed allocation in a dynamic instruction ledger. It maintains its own committed and speculative values, architectural-to-physical mappings, source producer identities, accepted-result status, active age order and expected retirement order. The test determines the expected source values from its own history; it does not read DUT operand values to predict results.

FU BFMs evaluate a deliberately distinguishable opaque data function:

```text
value = 3 * source0 + 5 * source1 + 7 * source2 + sign_extended_immediate
```

This tests source selection and lifetime without reusing a DUT execution helper. Controlled descriptors additionally produce branch redirects, head-only load/store metadata, serial flushes, predecoded exceptions and faults discovered by an FP FU. The latter are synthetic backend fault transactions, not a claim that ordinary RISC-V FP exception flags trap.

The monitor checks issue payloads against the independently predicted values and producer versions, checks accepted completions, and compares both retirement lanes against the oldest live model instructions. It reads DUT maps, PRF state and free bits only as observations to compare with its independently reconstructed expected ownership. It never derives its expected free set from the DUT free list. Architectural debug values must match the independent committed values on every checked cycle.

Random FU latency, independently randomized issue backpressure and randomized commitment stalls exercise held transactions and reordered completion. Per-seed nonvacuity gates require actual dispatch, issue, completion, retirement, faults, recovery, squashes, stale responses, both namespaces' exhaustion, old-source use, held issue requests, result conflicts, serial service, dual dispatch and dual retirement. The pass marker reports counts and the 12-bit baseline scenario mask as decimal `4095`.

## Requirement mapping

| Requirement | Executed baseline stimulus and checks | Limit or extension status |
|---|---|---|
| CPU10-V001 | Repeated writers with distinguishable values and intervening consumers; independent physical identity, source value and ordered commitment checks | Fixed worked sequence plus randomized repeated destinations |
| CPU10-V002 | Same-bundle RAW, WAW and WAR, partial dispatch, integer `x0`, writable FP `f0`; compare sources and stale mappings before each write | Two-lane accepted-prefix interface |
| CPU10-V003 | Hold commitment while exhausting each PRF independently; compare every free/owned bit and ensure no duplicate owner; allocate with simultaneous retirement; full ROB with zero-register destinations | 33/33 and 36/36 PRFs at an unchanged eight-entry ROB |
| CPU10-V004 | Mixed ALU/MDU/FP/serial results, random latency, held issue requests and result-bus conflicts; sources issue only after accepted durable data | Conservative wakeup; no speculative bypass timing |
| CPU10-V005 | Older commitment and younger allocation while a branch waits; replay surviving values, maps and allocations after redirects | Recovery reconstructs the surviving prefix |
| CPU10-V006 | Exact prebranch-owned → older-commit-freed → younger-reallocated → branch-killed lineage, once in each namespace | Requires `snapshot_reuse=2`; no historical free-list snapshot |
| CPU10-V007 | Eight nested-branch cases in which the younger branch resolves before its older dependent branch; repeated circular ROB reuse | No checkpoint slots exist to wrap; instruction-token and ROB reuse are tested |
| CPU10-V008 | Eight predecoded precise faults and four faults discovered at FU completion, with older long operations, younger register writes and a younger store | Fault delivery stays ordered; actual ISA fault causes checked at core level |
| CPU10-V009 | Delayed killed responses, physical index reuse before return, and new-owner value/busy checks | 64-bit generation wrap is asserted impossible within a run; reset is joint |
| CPU10-V010 | An old noncurrent value held by an intervening ALU consumer and a delayed serial store while newer writers progress | No early release even after operands are captured |
| CPU10-V011 | Ordinary distinct-destination allocation and copy-like dependency patterns remain correct under repeated overwrite and rollback | Move elimination and physical aliases are disabled; alias-specific extension bins do not apply |
| CPU10-V012 | Reset with reserved issue, FU work in progress, commitment stalled and an exhausted free list; reset maps, values, free sets and tokens checked | Joint reset also cancels the BFM's old external jobs |

The scenario mask identifies directed groups reached; it is not a percentage of all functional coverage cross-products. The explicit metrics and fatal checks provide additional nonvacuity evidence. `integer_exhaustion` and `fp_exhaustion` count checked cycles with zero free locations; they are not counts of distinct tests. `nested_recoveries`, `snapshot_reuse`, `late_reuse`, `full_queue`, and `old_sources` report exercised ownership and age relationships.

## Standalone development results

The finalized backend and unit bench passed the following Verilator 5.054 standalone campaigns before canonical stage integration. Each run observed 12 precise faults, 30 branch recoveries, both exact snapshot-leak lineages, eight nested recoveries, full-ROB pressure, eight reset epochs and scenario mask `4095`. Every run also met the manifest's per-event nonvacuity gates. These are backend preflight results; the stage's canonical evidence remains the authority for the complete integration suite.

| Integer / FP PRFs | Seed | Independent checks | Allocations | Retirements | Rejected stale responses | Integer / FP exhaustion cycles |
|---|---:|---:|---:|---:|---:|---:|
| 36 / 36 | 1 | 1,379,530 | 809 | 710 | 34 | 2,396 / 735 |
| 36 / 36 | 42 | 1,459,324 | 809 | 710 | 37 | 2,179 / 1,493 |
| 36 / 36 | 257 | 1,384,228 | 809 | 710 | 35 | 2,345 / 853 |
| 33 / 33 | 1 | 1,802,506 | 800 | 741 | 22 | 6,324 / 3,362 |
| 33 / 33 | 42 | 1,818,607 | 800 | 740 | 22 | 6,385 / 3,523 |
| 33 / 33 | 257 | 1,802,329 | 800 | 740 | 23 | 6,276 / 3,358 |

Every row uses eight ROB entries. Counts vary because timing alters which wrong-path operations allocate, issue or finish before a redirect. The tests compare the resulting live instruction history rather than assuming one fixed timing trace. Development logs are written under `build/cpu10-dev/`; the manifest schedules the same three seeds in both canonical tiers.

## Checker-negative experiments

`+MUTATE_LIFETIME` changes one observation to claim that a noncurrent source location became free while its consumer remains alive. The independent checker must fail with `CPU10_LIFETIME`.

`+MUTATE_RECOVERY` changes one post-redirect observation to hide a location that should be free. The independent checker must fail with `CPU10_RECOVERY_LEAK`.

These experiments inject corrupted observations into the testbench's checker boundary. They demonstrate sensitivity of the lifetime and recovery checks; they do not mutate the RTL and do not establish exhaustive mutation coverage. An expected negative run requires a nonzero exit with its intended checker ID. Timeout, missing marker or an unrelated fatal is a failure to demonstrate the negative.

## Direct reproduction

The repository runner's `unit` and `unit-small` tiers provide the normal entry points. For standalone backend development, the following compiles the regular configuration with the pinned Verilator executable. The command requires no UVM library because this narrow unit bench uses pure SV transactions and an independent SV model.

```sh
mkdir -p build/cpu10-backend-unit
.tools/python/verilator/bin/verilator --binary --timing --assert -j 1 \
  -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
  -MAKEFLAGS 'OPT_FAST=-O0 OPT_SLOW=-O0' \
  cores/cpu05/rtl/cpu05_pkg.sv \
  cores/cpu08/rtl/cpu08_pkg.sv \
  cores/cpu10/rtl/cpu10_backend.sv \
  cores/cpu10/tb/cpu10_backend_tb.sv \
  --top-module cpu10_backend_tb \
  --Mdir build/cpu10-backend-unit -o cpu10_backend_tb
build/cpu10-backend-unit/cpu10_backend_tb +SEED=1
build/cpu10-backend-unit/cpu10_backend_tb +SEED=42
build/cpu10-backend-unit/cpu10_backend_tb +SEED=257
```

For the smallest configuration, add `cores/cpu10/tb/cpu10_backend_small_tb.sv`, select `--top-module cpu10_backend_small_tb`, and use a distinct build directory and executable name. The unit's directed pool-fill loops assume at most `ENTRIES` spare locations per namespace; the checked 33/33 and 36/36 configurations satisfy that precondition. Full cores default to 48/48; their independent integration campaigns do not use those unit-specific fill loops.

For the two negatives, run the regular executable with `+SEED=1 +MUTATE_LIFETIME` or `+SEED=1 +MUTATE_RECOVERY`, capture both output and exit status, and check the exact ID described above.

## Remaining obligations

The [backend contract](backend-contract.md) describes the implemented ownership partition and event priorities. Assertions execute in simulation, including physical conservation and source protection. Formal proofs of rename-prefix atomicity, map ordering, lifetime conservation and all delayed-response interleavings remain open. Liveness relies on eventual FU response and eventual release of externally imposed backpressure; unit timeouts check progress under the campaign's finite delays.

The unit campaign establishes backend properties under its interface assumptions. Stage graduation additionally requires inherited processor and multicore regressions, the full-core UVM dynamic-dependency ledger and ISA reference comparisons, negative-checker evidence and the repository's documentation/evidence gates. Passing these unit configurations alone does not graduate CPU10.
