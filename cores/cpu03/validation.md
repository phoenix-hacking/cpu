# CPU3 validation record

> This record describes the earlier implementation. See [independent builds and verification](../../docs/standalone.md) for the current source sets and reruns.

CPU3 implements a five-stage RV32IMC core with local Zifencei synchronization,
an iterative M unit, and independent blocking instruction/data caches. This
record distinguishes the implemented checks, observed development runs, the
current canonical campaign, and remaining graduation work. Read it alongside
the [contract](verification/contract.md), [scenario map](verification/tests.md),
and [lesson](README.md).

The maintained [machine-readable summary](verification/evidence/summary.json)
is the intended authority for the current source revision. It binds input
files, binaries, runner scripts, commands, logs, and successful coverage by
hash. A passing development binary from before the per-CPU folder migration
cannot replace a fresh build using the current paths.

## Canonical campaign

The [recorded campaign](verification/evidence/summary.json) passed after fresh
builds using the per-CPU source layout. The report validated its prerequisite
results and source/build/run identities before accepting these measurements.

| Canonical metric | Recorded result |
| --- | --- |
| Observed tools | Verilator 5.054; Accellera UVM 2020.3.2; Z3 4.15.4 |
| Standalone | Four configurations; 312 program executions; 35,082 compared architectural events |
| Units | 49,152 compressed inputs; 1,456 arithmetic checks; 40 abort observations; 16 reset observations; 51 cache transactions |
| Positive UVM | 18 runs; 142 completed programs; 6,134 compared architectural events |
| Checker negatives | `CPU03_DIFF` and `CPU03_REFILL_OWNER` both detected as intended |
| UVM functional goals | 62/80 ordinary bins hit; 18 named bins remain open |
| Verification closure | Not claimed |

The four standalone configurations each execute the same 78-program suite
and require 40/40 base operations, 8/8 M operations, 26/26 compressed families,
13 adapted illegal encodings, and nonzero CPU03-V001–V012 observations.

| Seed | Background stalls | Maximum delay | Compared events |
| ---: | --- | ---: | ---: |
| 1 | Enabled | 5 | 8,767 |
| 42 | Enabled | 5 | 8,769 |
| 1 | Disabled | 5 | 8,767 |
| 20261205 | Enabled | 31 | 8,779 |

The UVM measurements below are **per seed**; each class passed at seeds 1 and
42 with the same completed-program and event counts. Reset tests also check
pre-reset work, so their event total is not only the completed final epochs.

| Positive UVM class | Completed programs per seed | Compared events per seed |
| --- | ---: | ---: |
| `cpu03_smoke_test` | 2 | 82 |
| `cpu03_random_test` | 16 | 1,680 |
| `cpu03_muldiv_test` | 12 | 168 |
| `cpu03_compressed_test` | 8 | 344 |
| `cpu03_cache_test` | 8 | 228 |
| `cpu03_selfmod_test` | 8 | 112 |
| `cpu03_fault_test` | 4 | 14 |
| `cpu03_reset_test` | 5 | 211 |
| `cpu03_latency_test` | 8 | 228 |
| **Per-seed total** | **71** | **3,067** |

The record names Git revision `6cb2a2ecf2a54bab840a41c17d5ae76098366afd`
and explicitly records an uncommitted development tree. Its source hashes,
build manifests, binary hashes, and run sidecars identify the actual tested
inputs; that revision alone does not describe the changes being measured.
The [verification workflow](https://github.com/phoenix-hacking/cpu/actions/workflows/verify.yml)
regenerates evidence from a clean checkout for the published commit. A workflow
definition or this local report does not itself assert that a remote run passed.

## Reproduction

The pinned baseline is Verilator 5.054, official Accellera UVM 2020.3.2, and Z3
4.15.4. Authored RTL, reference semantics, test stimulus, assertions, and UVM
components are SystemVerilog. Python/shell orchestrate builds and evidence;
the simulator generates C++ as a build product.

```sh
make bootstrap
make test CPU=3 SEED=1
make unit-test CPU=3
make uvm CPU=3 TEST=cpu03_selfmod_test SEED=42
make regress CPU=3
make coverage CPU=3
make report CPU=3
```

`regress` includes four standalone configurations, units, nine positive UVM
classes at seeds 1 and 42, two checker negatives, and curriculum checks. The
positive classes are smoke, random, muldiv, compressed, cache, selfmod, fault,
reset, and latency. `report` validates existing results; it does not execute a
missing prerequisite. CPU3 logs and the working summary are in
`build/cpu03/results/`, successful coverage is in `build/cpu03/coverage/`, and
annotated sources are in `build/cpu03/coverage-annotated/`.

Strict RTL and standalone/unit builds use `-Wall`, timing, assertions, and
tracing. UVM has the separately documented library lint policy and still runs
strict RTL lint. Only the two documented no-DPI library warning IDs are
permitted by the result runner. A workflow file, compilation, or simulator exit
code is not sufficient evidence of a completed checked campaign.

## Observed development baseline

The following whole-core executions were completed **before the source-folder
migration**. They establish useful baseline behavior, not the canonical result
for the final source layout.

| Configuration | Programs | Compared events | Base | M | Compressed families | Illegal cases |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Seed 1, no background stalls | 78 | 8,767 | 40/40 | 8/8 | 26/26 | 13 |
| Seed 1, maximum random delay 5 | 78 | 8,767 | 40/40 | 8/8 | 26/26 | 13 |
| Seed 37, maximum random delay 17 | 78 | 8,756 | 40/40 | 8/8 | 26/26 | 13 |

These are repeated executions of the same 78 named/parameterized programs
under different data/timing seeds. Different seeded branch choices explain
different retirement totals; they are not additional independently designed
scenarios. Each run required nonzero CPU03-V001–V012 observations. The seed-1
run checked 281 writeback words, 41 successful compressed retirements, a
successful 32-bit line-split instruction, and a separately checked split-fetch
fault. Error and reset programs deliberately terminate before a final cache
flush when that is the behavior under test.

The standalone `+MUTATE_TRACE` baseline printed its mutation trigger and then
failed specifically with `CPU03_DIFF`. This demonstrates retirement-checker
sensitivity. It does not count as an actual RTL mutation.

## Unit evidence

The canonical unit run checked 49,152 compressed patterns, of which 28,823 are
legal in the selected integer RV32C contract; all 26 families are represented.
It also checked 1,456 arithmetic results, 40 abort observations, 16 reset
observations across M/cache tests, and 51 cache transactions. Unit evidence is
separate from whole-core retirement comparison: exhaustive decoder inputs do
not mean exhaustive pipeline or cache state-space coverage.

## What the architectural comparison checks

The independent model implements instruction meaning without using the DUT's
decoder, compressed expansion, ALU, or iterative arithmetic. It preserves the
original compressed bits, instruction length, effective memory address, lane
masks, raw aligned memory data, destination effect, next PC, and trap metadata.
M operations include signed high-half products, zero divisors, signed overflow,
and remainder signs. The compressed tests distinguish hints, reserved forms,
unsupported floating-point forms, and RV64-only encodings.

The whole-core suite executes all 40 base operation categories and adapts the
13 illegal-encoding cases to the new ISA. M and FENCE.I are now legal, and
halfword-aligned targets are legal with IALIGN=16. A 32-bit instruction starting
at byte offset 14 is assembled across a cache line; a failed second half keeps
the original instruction PC and reports the second-half address.

CPU3's architectural memory is separate from endpoint backing memory. Stores
update architectural bytes at retirement. Only completed successful external
writes update backing bytes. The standalone memory agent requires a retired
dirty owner and correct data before accepting a writeback. Its independently
planned uncached-access queue rejects extra, missing, misaddressed, and wrongly
masked device effects. Normal fenced epilogues compare all 65,536 RAM bytes.

UVM retains independent architectural and physical predictions, dirty-owner
checks at accepted writes, device-write effect counts, and final memory
comparison. Its cache observer tracks miss ownership, successful word beats,
and an independent invalidation generation. Installation requires four
successful beats and the current owner generation. The monitor publishes the
pre-edge install observation only after the bus-response analysis has updated
the ledger.

## Deliberate negative observations

| Checker test | Controlled change | Required rejection |
| --- | --- | --- |
| `cpu03_mutation_test` | Add two bytes to the observed next PC of a compressed retirement | `CPU03_DIFF` |
| `cpu03_stale_refill_mutation_test` | After a real invalidation, report an old owner generation on a later I-cache install | `CPU03_REFILL_OWNER` |

The runner requires exactly the intended fatal, zero unrelated errors, no
completed positive summary, and a consistent source-bound run. Negative
databases are excluded from successful coverage merging. A compiler failure,
watchdog, unrelated assertion, or empty campaign cannot stand in for the
required rejection. These factory overrides test monitor/scoreboard
boundaries; no automated CPU3 RTL-mutation campaign is claimed.

## Coverage and requirement interpretation

The [test map](verification/tests.md) gives concrete checks for all twelve
stable scenario families. Its strongest distinctions include old victim tag
versus new demand tag, masked-byte ownership, all four failed writeback/refill
beats, a retained dirty victim after failure, self-modifying code, exact-once
uncached requests, and changed-program recovery after active reset.

The merged 18 positive UVM databases hit **62 of 80 ordinary functional bins**.
All eight M-operation bins are hit; the compressed programs hit 10 of 26
families. The 18 open bins are:

| Coverpoint | Open bins |
| --- | --- |
| `retire_cg.operation_cp` | `base[23]` (AUIPC), `base[99]` (conditional branch opcode) |
| `retire_cg.compressed_family_cp` | `family[0]` C.ADDI4SPN, `[1]` C.LW, `[2]` C.SW, `[4]` C.JAL, `[6]` C.ADDI16SP, `[7]` C.LUI, `[11]` C.SUB, `[14]` C.AND, `[15]` C.J, `[16]` C.BEQZ, `[17]` C.BNEZ, `[19]` C.LWSP, `[20]` C.JR, `[22]` C.EBREAK, `[23]` C.JALR, `[25]` C.SWSP |

The report retains 120 serialized ignored bins separately, four of which were
hit; they are not coverage goals. No illegal bins are defined in this CPU3
environment. The collector excludes both `ignore_bins` and `illegal_bins`
metadata from the goal denominator and rejects any hit illegal bin.

Standalone execution and exhaustive independent expansion provide different
evidence for the remaining compressed families. UVM covergroup counts,
standalone family counters, decoder enumeration, and RTL code coverage must
not be combined into a single percentage. Synthetic fetch-error/interrupt
records do not represent an ordinary compressed instruction and cannot earn
a legal family bin. The full hierarchical bin names remain in the summary.

The global UVM database also contains library, testbench, and model coverage;
its aggregate code percentage is not a DUT coverage score. Named open bins
and planned but unimplemented crosses remain open until separately exercised
or justified. Filling the implemented bins alone does not prove every
reachable memory/timing/fault combination or establish formal liveness.

## Scope and remaining graduation work

The executable baseline has two **1 KiB direct-mapped caches with 16-byte
lines**, one outstanding owner per channel, and a conservative global
maintenance scan. Cache-disabled operation, associativity variants, line-size
sweeps, nonblocking misses, and performance ablations are not implemented
results. No measured frequency, area, energy, or commercial-performance claim
is inferred from simulation cycle counts.

CPU3 uses terminal teaching faults. It does not include CPU4's privileged
controller, real platform devices, virtual memory, coherence, or an operating
system. Reset jointly cancels CPU and endpoint ownership and cannot undo
already completed effects. Eventual completion assumes fair request acceptance
and response delivery.

The normative ISA pin remains the repository's 20250508 source snapshot. Full
functional/code coverage, external ISA certification, Spike/Sail differential
qualification, formal proof, four-state X-propagation, CDC/RDC, synthesis/PPA,
FPGA, and silicon results require separate evidence. The stage remains
implemented with verification closure and full graduation unclaimed.
