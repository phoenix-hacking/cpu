# CPU20 measured results

Built on CPU19 commit `18e5cdc`, the first two waves cover the four-way bank and the 32-hart physical-memory profile. The [local contract](contract.md) defines the timing model, counters and excluded platform features. [Recorded results](verification/results.json) contain the simulator summaries, coverage counts, first mutation failures and hashes of the sources and replay scripts.

## What changed when prefetching was enabled?

Every row below replays the same 256 reads with one idle service cycle after each read. All profiles use four ways. The combined profile rotates among stream, stride and temporal offers. The experiment isolates prefetch selection by disabling partitioning and SHiP for these rows.

| Demand sequence | No prefetch hits | Stream hits | Stride hits | Temporal hits | Combined hits | Combined issued | Combined useful | Combined unused |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Cycling through 16 tags | 0 | 240 | 208 | 239 | 247 | 248 | 247 | 0 |
| Two hot tags interleaved with a scan | 175 | 181 | 175 | 175 | 181 | 124 | 7 | 116 |
| Sequential, then step by seven modulo 16 | 1 | 121 | 105 | 223 | 173 | 236 | 173 | 62 |

On the repeating scan, 247 of 248 combined offers that entered the queue were consumed. On the hot-set workload, 124 issues bought six additional hits. After a phase change, temporal prediction alone delivered 50 more hits than the combined policy. An issued line can remain resident when measurement stops. Displacement events are a proxy for pollution, so the paired hit counts give a better measure of net effect.

## Mesh experiment

The [program checker](tb/cpu20_system_tb.sv) follows each retirement, validates the full message against its accepted packet, checks the peer handoffs and requires each old AMOADD.D value from 0 through 31 exactly once. Each timing seed ran with unpartitioned SRRIP and with partitioning, signature insertion and the three automatic prefetchers together.

| Seed | Retired per run | Messages sent and delivered per run | Cycles per run | Baseline hits / accesses | Adaptive hits / accesses | Adaptive fills / useful / writebacks |
|---|---:|---:|---:|---:|---:|---:|
| 20 | 864 | 990 | 2,473 | 191 / 224 | 174 / 224 | 48 / 0 / 18 |
| 71 | 864 | 990 | 2,464 | 191 / 224 | 174 / 224 | 48 / 0 / 18 |

The combined policy lost 17 hits and added 18 dirty writebacks. This experiment varies three mechanisms together, so it cannot assign the regression to any one of them. Both configurations serve backing data in one cycle. Equal cycle counts here give no estimate of performance with external DRAM.

## Checks and coverage

The fast campaign used seeds 20, 71 and 2026. The independent [SystemVerilog monitor](tb/cpu20_monitor.sv) checked 458,166 bank operations including speculative fills, invalidations and masked writes. It maintained architectural bytes, an iterative replacement model, per-origin predictor counters, pending lines, issue times and a displacement history. At each clock it compared the observed age and metadata state, grant, old data and PMU. Duplicate, blocked and unsafe-offer PMU counts use the corresponding event outputs. Directed cases check those events separately.

| Scenario | Recorded scope |
|---|---|
| V001 | 655,360 policy combinations across every valid mask, owner mask, requester group, legal split and four-way RRPV vector. 48 resident crosses plus two cold cases. Hits and invalidations sample their target. Misses sample resident ages before aging. A tie requires a second valid line with the same age. An entirely empty set has no resident age or possible hit. |
| V002 | 32 combinations of prior confidence, reuse, collision with the preceding trained signature and domain. The scoreboard checks the full counter array even on invalidation and speculative replacement. |
| V003 | 16 live transitions combining both endpoint quotas, both requesting owners, both initial occupancy splits and clean or dirty residents. The suite explicitly invalidates survivors before checking total writebacks and rereading the original lines. |
| V004 | 12,672 address tests in 56 cells. Seven reachable signed-step classes cover zero, either direction on-page, either direction crossing a page, and wrap at either end. Each crosses all eight combinations of current version, read permission and normal memory. Integrated checks reject wrong homes, devices, stale helpers and denied lines. |
| V005 | Repeated successors, version changes, external helper rejection, duplicate suppression and budget saturation passed. Integrated runahead and autonomous irregular pointer traversal remain open. |
| V006 | 16 cases pair first demand before offer, before fill, after fill or after removal with repeated offers and an intervening conflicting scan. The demand-first case suppresses a resident duplicate. A separate test displaces a demand line and forces the corresponding pollution event. |
| V007 | 18 cases start with all four producers offering, vary pending occupancy from zero to two, gate speculative service both ways and check the three mandatory grants. An additional 600 consecutive mandatory requests drain before speculative fills. This checks bank-local arbitration. |
| V008–V010 | The physical hint guard does not implement translation. Shared walker, shootdown, page-size and merged-permission tests remain open. |
| V011–V012 | Cold reset, live queue cancellation, revocation and disable cases passed. Warm restart, translation races and a stale-walk mutant remain open. G001 remains open. |

The [UVM campaign](verification/uvm/cpu20_uvm_top.sv) checks 3,072 mandatory transfers. The native cross covers three ports, two owners and four operations with 128 samples per cell. UVM reported zero errors and zero fatals. Its two startup warnings concern the optional DPI interface and the resulting omission of component-name validation. The 24 UVM cells and 188 named SystemVerilog cells total 212. They measure the listed finite cases only.

The [negative suite](verification/mutations.py) builds separate copies with one change each. The expected first failures are RRIP aging (`A20_RRIP`), training the incoming signature (`A20_SHIP`), losing a late event (`A20_FEEDBACK`), blocking mandatory service when both speculative slots are full (`A20_RESERVATION`) and ignoring normal-memory revocation (`A20_FEEDBACK`). Build failures or unrelated failures do not count.

## Hardware checks

The integrated design passed Verilator lint with `SYNTHESIS` defined. From the root, `make hardware-check CPU=20` checks the bank, home and processor, then elaborates the whole system hierarchically. The 84 RTL files contained 510 statically bounded loops. This check does not measure timing or physical area.

## Reproduction

Use Verilator 5.054 and Accellera UVM 2020.3.2 from the repository bootstrap. The UVM compile uses one job to limit peak memory. Run `make wave1 CPU=20` or `make wave2 CPU=20` from the root. Fresh results go to the stage's ignored build directory. `make report CPU=20` checks the preserved record against current source hashes, reconstructs coverage, exercises archive rejection tests and audits the original requirements. The full stage still needs translation, restart, inherited software and formal qualification. These runs provide no PPA, hardware timing, ISA certification or Linux boot claim.
