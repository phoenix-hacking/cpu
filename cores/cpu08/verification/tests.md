# CPU8 executable test mapping

The [manifest](sources.json) is the exact ordered source list, run list, minimum-work gate and expected-failure policy. `make regress CPU=8` performs strict RTL lint and all declared campaigns. `make coverage CPU=8` merges only successful, source-bound UVM coverage; `make report CPU=8` rejects missing, stale, vacuous or incorrectly terminated runs.

## Campaigns

| Tier | Executable and purpose |
|---|---|
| `unit` | `cpu08_backend_tb`: four-entry independent dynamic ledger, synthetic delayed FUs, operand ownership, ordered state snapshots and result fairness. |
| `execution` | `cpu08_execute_unit_tb`: genuine bit-serial MDU against independent wide SV arithmetic; all M/MW variants, signed extremes, division by zero, request/result stalls and reset. |
| `fast` | `cpu08_tb`: 14 real scheduling programs in seven categories, four memory timing/seed configurations; independent architectural interpreter and bus checks. |
| `inherited` | 23 inherited RV64 integer, M/A/C/F/D, CSR, fault and memory programs under four configurations. |
| `smp` | Actual two-hart privileged software against the coherent fabric under four configurations; architectural per-hart models plus independent global coherence ordering. |
| `uvm` | Real Accellera UVM 2020.3.2 classes on Verilator: constrained sequence items, sequencer, active memory BFM, passive observations, architectural scoreboard, dynamic source ledger and covergroups. Sixteen positive test classes at two seeds and two exact checker negatives. |

The seven new program profiles are versions, branch recovery, queue pressure, FP versions, serial memory, precise fault, and compressed fetch straddles. The source is [cpu08_program_pkg.sv](../tb/cpu08_program_pkg.sv). The same programs run on CPU9 and CPU10; their architectural results must agree even when dispatch/completion timing differs.

## Named scenario evidence

| Plan ID | Implemented checks and remaining scope |
|---|---|
| CPU08-V001 | Unit long-MDU/FP/head-memory tests and real versions/pressure programs observe completion ahead of the head, while the interpreter checks ordered retirement. |
| CPU08-V002 | Unit captured-source ledger and UVM source map/value checks cover pending/completed/committed sources. Exhaustive timing crosses remain open. |
| CPU08-V003 | Unit explicit available-capacity WAW stall; live-writer assertions and UVM allocation ledger enforce reservation through retirement. |
| CPU08-V004 | Distinct old/new values in unit and real versions programs check WAR capture; issue checks retain the assigned dynamic source. |
| CPU08-V005 | Unit precise fault and real misaligned-load program preserve older effects and discard younger writes; the serial service ledger blocks younger stores. |
| CPU08-V006 | Four-entry unit wrap/full/commit-stall and eight-entry program pressure; queue-conservation, unique-token and prefix checks. |
| CPU08-V007 | Independently delayed synthetic FUs create result conflicts and measure bounded arbitration; UVM samples real result contention. |
| CPU08-V008 | Unit early redirect preserves older long execution and removes younger ownership; real branch stream also exercises repeated dynamic instances of one PC. |
| CPU08-V009 | Unit killed FP result arrives after queue-slot reuse; independent lifetime/architectural-state checks reject an effect on the new owner. A missing-generation RTL mutant is a remaining graduation experiment. |
| CPU08-V010 | Unit port compatibility, held request stability and fair result acceptance. Formal scheduler liveness under arbitrary service remains open. |
| CPU08-V011 | Head-only serial requests plus real stores/loads/AMOs and two-hart MMIO/IPI software. Speculative LSQ timing and arbitrary RVWMO outcomes belong to later work. |
| CPU08-V012 | Unit joint reset with live work, MDU request/held-result reset, UVM reset during occupied unfinished execution. Warm reset/dirty-cache persistence is not implemented. |

These rows map executable observations to the curriculum requirements; they do not close every cross or formal obligation in the [graduation plan](../verification.md).

## Checker sensitivity and coverage

`cpu08_arch_mutation_test` changes an observed integer retirement value and must fail only with `CPU08_ARCH_VALUE`. `cpu08_source_mutation_test` changes a captured dependent operand and must fail only with `CPU08_SOURCE_VALUE`. These are observation mutations that demonstrate checker sensitivity; they are not RTL fault injection. They contribute no successful-run coverage.

Ordinary covergroups include ISA classes, lengths, traps, data widths/signs/FP flags, occupancy, dispatch/retirement width, result contention, execution ports and the integer/FP × committed/pending-source cross. Illegal bins detect unsupported occupancies, widths and ports. The generated report retains every unhit ordinary bin and reports illegal bins separately. There is no universal functional-coverage closure claim.

## Commands

```sh
make -C cores/cpu08 test SEED=42
make -C cores/cpu08 unit-test
make -C cores/cpu08 inherited-test
make -C cores/cpu08 smp-test
make -C cores/cpu08 uvm TEST=cpu08_versions_test SEED=42
make regress CPU=8
make coverage CPU=8
make report CPU=8
```


Side-effect authorization is consumed once per dynamic serial owner. The UVM
serial program also executes a store/load in byte-backed uncached space;
nonvacuity checks require both the independent authorization and the direct
physical write to be observed. Dirty-line evictions compare against the
visibility ledger, while an outstanding direct store compares against its
independently predicted effect. Actual device semantics are exercised by the
separate platform/SMP demonstrations.

## Precise-state and late-completion checker negatives

The unit bench independently tracks the circular slot associated with each accepted allocation, alongside its lifetime token. An accepted killed response must have a known historical owner. The positive unit campaign additionally requires at least one such response to arrive while the same circular slot holds a different live token.

Two unit observation modes exercise the graduation checks:

| Mode | Corrupted observation | Required rejection |
|---|---|---|
| `+MUTATE_EARLY_WRITE` | A younger completed operation appears to update the architectural register snapshot before the oldest instruction retires | `CPU08_UNIT_PRECISE_STATE` |
| `+MUTATE_STALE_COMPLETION` | After real kill/late-return/slot-reuse events, the old response value replaces the new owner's observed retirement value | `CPU08_UNIT_ORDERED_VALUE` |

The independent committed values, dynamic source graph and expected results stay unchanged. The modes demonstrate sensitivity of the normal precise-state and retirement-value checkers. They are observation mutations, with exact failure policies in the stage manifest; they do not claim injected RTL defects or arbitrary-latency formal proof. The [requirements ledger](requirements.json) retains the full planned interaction cross.

## Executed checker-negative graduation gate

The exact required checker experiments are recorded in [checker-negatives.json](evidence/checker-negatives.json). Each is paired with a passing unmutated run of the same source-bound binary. The extractor rejects multiple actual fatal records even if the UVM summary says one, unrelated failures, positive completion markers, and retained negative-run coverage. Regenerate the record with `python3 tools/report-checker-negatives.py --cpu 8` from the repository root after the canonical regression. This closes only the specific checker-sensitivity obligation; the [requirements ledger](requirements.json) separately retains every mandatory scenario, interaction cross and formal/graduation obligation.
