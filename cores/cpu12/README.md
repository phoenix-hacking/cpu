# CPU12 — Four-wide decoupled frontend

**Status:** the integrated RTL has passed all 17 declared finite [graduation requirements](verification/requirements.json), with 199 canonical outcomes, 126/126 ordinary UVM bins, complete declared frontend/predictor/backend products and 384 full-core measurement rows. Read the [validation record](validation.md), [qualification method](../../docs/cpu11-cpu12-qualification.md), and [publication history](../../docs/cpu11-cpu12-publication.md) for the source-bound results and their limits. Prerequisite: [CPU11](../cpu11/README.md). Next: [CPU13](../cpu13/README.md).

## Supply the execution engine continuously

CPU11 can overlap execution and memory misses, but a coupled front end stops prediction whenever instruction fetch or decode stalls. CPU12 separates future-PC production from consumption with a fetch target queue (FTQ), and widens fetch/decode/rename/retirement to four instructions. The backend retains its prior functional-unit mix initially, so the experiment can reveal whether instruction supply was actually limiting throughput.

Prediction and fetching are distinct activities. An FTQ entry describes a predicted fetch region, its terminating control transfer, and lookup/recovery metadata. Demand fetch consumes older entries; an optional instruction prefetch engine examines younger entries. Keeping an FTQ does not automatically implement prefetching. [BOOM's fetch documentation](https://docs.boom-core.org/en/latest/sections/instruction-fetch-stage.html) is an inspectable example of the separation.

## Worked producer/consumer timeline

The predictor creates regions A, B, C, and D while demand fetch waits for A's I-cache miss. A prefetch scanner can request B and C early, subject to translation, permissions, duplicate detection, and resource limits. When A arrives, decode consumes A while already-resident B follows with less delay.

Now suppose A contains an unrecognized taken branch. Decode discovers it and redirects to E before execution would otherwise resolve it. B/C/D become wrong-path FTQ entries. Invalidate their instruction delivery and checkpoint lineage. Their already-issued cache fills may still arrive; mark them with old epochs so they cannot re-enter decode as current work. Such fills can still consume bandwidth or displace useful lines. Architectural squash does not undo all microarchitectural effects.

Separate FTQ lifetimes: prediction allocation, prefetch scanning, demand consumption, and retirement/training need not move together. Freeing an entry as soon as decode consumes it loses the saved index/history needed when its branches later retire. Keep immutable IDs or equivalent ownership until every consumer has finished.

## A hierarchy of control prediction

Use a small fast BTB/direction predictor for immediate steering, followed by a larger TAGE-class predictor that can override it. Add a tagged indirect-target predictor, a recoverable RAS, and multiple branch positions per fetch block. The first predicted taken branch in program order determines the next region; later branches in that block do not contribute speculative history along the discarded suffix.

TAGE combines a base predictor with tagged tables indexed using geometrically increasing history lengths. The longest matching history usually provides the direction; usefulness and allocation policies retain contexts that add value. Folded history compresses long histories incrementally. Tags reduce destructive aliasing but do not remove it. [The original TAGE work](https://jilp.org/vol8/v8paper1.pdf) and [BOOM's backing-predictor documentation](https://docs.boom-core.org/en/latest/sections/branch-prediction/backing-predictor.html) provide algorithm and recovery context.

Save the actual lookup indices, provider information, and relevant history. Train from that metadata, not from whatever history is current at retirement. Maintain speculative and committed history/checkpoint state, including folded-history and RAS recovery. A late override must be tied to its original FTQ generation; otherwise an old correction can redirect a newly reused entry.

Indirect targets and returns need separate metrics and mechanisms. A direction predictor cannot invent a missing target. RAS push/pop/pop-plus-push actions follow RISC-V link-register hints; finite-depth overflow, underflow, coroutines, and wrong-path calls require defined fallback behavior.

## Prefetch and translation discipline

Begin with next-line prefetch, then FTQ-directed candidates. Coalesce resident/outstanding lines and reserve demand capacity. A prefetch is nonbinding: it cannot deliver a synchronous architectural fault, authorize execution without permission checks, or perform a side-effecting MMIO access. Demand fetch still reports an instruction fault at the correct architectural instruction, including a compressed/32-bit boundary crossing.

Use an explicit translation policy. The initial prefetcher may stay within a translated page; an extension performs permission-aware page-crossing translation with independently tagged outstanding walks. `SFENCE.VMA`, context changes, and `FENCE.I` must prevent stale translations or code bytes from becoming executable through a late prefetch response.

Deeper runahead can improve timeliness and worsen pollution simultaneously. Let occupancy, branch confidence, MSHR pressure, and useful/late-prefetch counters control a bounded lookahead window. Confidence measures likely path correctness; utility measures whether fetching that line helps. They are related but not identical.

## Implemented SystemVerilog structure

| Module | Responsibility |
|---|---|
| `cpu12_aligner4` | Four real mixed-length decoder inputs from an authorized 32-byte window; precise missing-halfword faults. |
| `cpu12_predictor` | Multi-position tagged BTB, fast direction, tagged geometric-history backing prediction, tagged indirect targets, complete RAS/history checkpoints. |
| `cpu12_frontend` | Separate FTQ prediction/prefetch/demand/retirement lifetimes, four-wide decode buffering, exact token recovery and bounded nonbinding prefetch. |
| `cpu12_core` | Four-wide CPU11 PRF/backend, LSQ and nonblocking data cache with the inherited execution/privilege service. |
| `cpu12_smp` | Two CPU12 harts on the inherited coherent fabric, DMA and quiesced reset interface. |

The 64-bit external memory response is narrower than four arbitrary 32-bit instructions. Four-wide instruction supply is delivered from the buffered window; cache misses and refill bandwidth remain visible limitations. The initial FTQ has eight 16-byte regions; the backend default has sixteen entries. Neither width increase duplicates the execution-port mix. Exact parameter bounds, training policy, page restriction, reset assumptions and public ownership events are specified in the [interface contract](verification/interface.md).

## SystemVerilog build and history

Read the FTQ and request ownership records in `cpu12_frontend`, then follow `cpu12_aligner4` into the four decoder lanes. `cpu12_predictor` contains the tagged tables, saved lookup context, indirect-target table and full RAS snapshots. The shared CPU11 backend expands rename/commit to four lanes while preserving prefix acceptance and youngest older producer selection. Hold memory/cache timing constant when changing one of these mechanisms.

The historical analogy is the decoupled-fetch/FDIP research line: prediction runs ahead to expose future instruction addresses. The [1999 scalable-front-end research](https://cseweb.ucsd.edu/~calder/abstracts/ISCA-99-FTB.html) belongs to that lineage; advanced commercial predictor internals are often undisclosed. Treat research ideas and open implementations as sources, not as exact models of a named current product.

## Measurement and graduation

Sweep FTQ depth, predictor state, instruction-cache latency, and prefetch degree independently. Report useful instructions delivered per cycle, frontend-empty cycles, direction/BTB/indirect/RAS misses, override frequency and usefulness, prefetch accuracy/timeliness, extra traffic, and stale responses discarded. Separate prediction-only decoupling from the incremental benefit of prefetching.

The recorded [full-core experiment](verification/evidence/frontend-experiments.json) holds each workload and memory-timing configuration fixed while varying FTQ depth 2/8, prefetch disabled/enabled and prediction disabled/enabled. Eight programs, three response delays and two seeds produce 384 observations. Complete architectural state agrees across the 24 configurations for each program/seed group. The measurements retain improvements and regressions; separate predictor-only traces report accuracy without using it as an IPC estimate.

Complete [verification](verification.md), [assessment](../../docs/assessment.md), and [source attribution](../../docs/sources.md). Show why a larger FTQ can hurt a branch-dense workload, why lookup metadata survives beyond decode, and how a wrong-path instruction-page fault disappears while the corresponding demand-path fault remains precise.

## Run the teaching checks

After the repository toolchain setup, the manifest selects the real CPU12 DUT and the appropriate independent oracle:

```sh
make CPU=12 lint
make CPU=12 unit-test
make CPU=12 fast-regress
make CPU=12 inherited-test
make CPU=12 smp-test
make CPU=12 uvm-regress
# Complete all original and added tiers, bind evidence, and require graduation.
make qualification CPU=12 JOBS=1
make graduation CPU=12
```

The [unit-oracle guide](verification/unit-oracles.md) explains what each mandatory mask proves. Once canonical unit logs exist, `python3 cores/cpu12/verification/report-unit-interactions.py` validates their current source, binary and runner provenance and records measured partial matrices. This subset report does not establish the broader obligations. Their complete finite products and additional graduation gates are validated separately by `tools/finish-stage.py` and the source-bound certificates linked in the validation record.

### Why an available prefix must sometimes leave early

With a two-entry FTQ, suppose both regions have finished delivery but three instructions remain in the decode queue. Their references prevent the FTQ slots from being freed. Waiting for a fourth instruction would also prevent the predictor from allocating the region that contains it. This is a circular wait, even though no memory request is stuck. The frontend therefore drains its available dispatch prefix whenever the FTQ is full. The four-wide port still accepts four instructions when available; the minimum-size queue campaign checks that a partial tail cannot block progress.

### Separate a fast miss from a backing miss

A fast direction table can disagree with a tagged provider that is correct. If the instruction reaches decode before the backing answer returns, the core still recovers architecturally, but the backing predictor should not allocate a longer-history entry merely because the fast layer missed. Inspect the saved provider/alternate directions at training. The independent predictor test deliberately changes the fast index through another history context and checks that the correct backing decision does not trigger misallocation.
