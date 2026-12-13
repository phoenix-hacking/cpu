# CPU21 — Multichannel DRAM processor

**CPU21 has passed all three waves and G001 for its declared contract.** Its two-channel controller serves two coherent profiles. A 64-hart program tests scale on a 4 × 8 mesh. The [full-memory platform](graduation/README.md) connects the graduated CPU20 design to 16 MiB of timed DRAM. It runs 32 harts through Sv39 remapping, live link retraining and two instrumented Linux 6.12.60 early boot orders with kernel vector checks.

Start with the [operating contract](contract.md), [wave plan](wave-plan.md), [measured results](validation.md) and [policy comparison](verification/measurements.csv). The original lesson follows.

```sh
make bootstrap
make wave1 CPU=21
make wave2 CPU=21
make report CPU=21
make g001 CPU=21 JOBS=2
make mesh-kernel CPU=21 GUEST_DIR=/path/to/guest32/build
make wave3 CPU=21 GUEST=/absolute/path/to/guest/build
```

The commands above run at the repository root. The two kernel commands use different images. See the [32-hart build instructions](graduation/README.md) and the [original Wave 3 guest](validation.md). To work from a detached copy of this folder, provide Verilator 5.054 on PATH and set UVM_HOME to the Accellera UVM 2020.3.2 installation. Run `make test`, `make unit`, `make system`, `make uvm` or `make wave2`. Use `make check` for the first two archives and `make -f verification/wave3/Makefile wave3-check` for the original integration archive. Run `make -f graduation/tests.mk check` for all three local archives with Python alone.

## Why a memory request becomes several commands

CPU21 targets a roughly thirty-two-physical-core configuration, with sixty-four harts when SMT2 is enabled, and connects the coherent hierarchy to multiple modeled DRAM channels. Core count is a configurable learning target, not evidence that a full implementation exists. Firmware describes memory ranges and interleaving; a uniform system need not yet expose NUMA. The controller accepts tagged byte-addressed transactions and emits an abstract `ACT/PRE/RD/WR/REF` command stream to a SystemVerilog DRAM model.

[Rixner et al., Memory Access Scheduling](https://groups.csail.mit.edu/cag/PSRG/papers/rixner_isca27.pdf), explains the historical opportunity: requests to an open row, another bank, and a conflicting row consume different resources and delays. The project DRAM report extends this into fairness, refresh, and modern timing constraints. A scheduling paper or vendor patent is not evidence of a particular shipping controller's undisclosed policy.

## Follow a row conflict

Suppose bank 0 has row A open and a request needs row B. A legal sequence may require `PRE` to close A, a wait of at least tRP, `ACT` to open B, then at least tRCD before `RD`. The precharge itself must respect constraints such as tRAS since activation and applicable read/write recovery intervals. Another bank can sometimes make progress while these intervals elapse, subject to rank-wide and bank-group restrictions in the selected timing model.

Use one pinned, internally consistent timing configuration throughout the DUT and independent checker. Do not combine a convenient tRCD from one device with a refresh or bank-group rule from another. The model records command history and independently checks tRCD, tRP, tRAS, tRRD, tFAW, command spacing, read/write turnaround, and refresh eligibility/deadlines for the declared device abstraction. These are digital command obligations; signal training, analog margins, and electrical PHY compliance are outside this stage.

A scheduler chooses among legal candidates. A timing guard determines eligibility; the policy must not redefine legality to improve throughput. First-ready/first-come-first-served scheduling favors ready row hits, but a continuing stream to A can delay an older request to B. Add age or bounded-service intervention and quantify the tradeoff. Write batching reduces bus turnarounds, yet must include a bound that lets reads and refresh make progress.

## Incremental SystemVerilog construction

Build `addr_map` with explicit channel/rank/bank/row/column fields and tests for every boundary. Add `bank_state`, then `timing_guard`, before implementing `cmd_sched`. Keep `rwq` entries identified until their full read response or completed write outcome is accounted for. Splitting one cache line across bursts must retain byte enables and reassembly identity. Merging requests requires a stated dependency policy; it cannot lose an intervening write.

Add `refresh_ctrl` with deadlines and controlled deferral, then `channel_arb` and `dram_ctrl`. Track refresh debt explicitly if the chosen model permits postponement, and force service before the allowed bound. Do not make a test pass by stopping its clock before a refresh obligation comes due. Queue overflow applies backpressure; it never silently drops a request.

The memory model stores bytes and models command effects independently from the scheduler. Its legality checker consumes only the observed command stream, clock, and configuration, rather than reading the DUT's ready bits. An end-to-end scoreboard matches accepted requests with data/completion by transaction identity, allowing legal channel reordering. Reset defines whether outstanding writes drain or the whole simulated memory subsystem is reinitialized; an arbitrary controller reset cannot pretend acknowledged writes vanished harmlessly.

## Measure throughput and the cost of waiting

Compare open-page and closed-page policies, channel mappings, queue depths, and first-ready versus bounded-age scheduling. Use sequential streams, alternating-row conflicts, bank-parallel random accesses, read/write mixtures, vector bursts, and a latency-sensitive stream beside a bandwidth-intensive one. Separate offered bandwidth, accepted requests, command utilization, and completed useful bytes.

Report row-hit rate, bank-level parallelism, refresh overhead, turnaround cycles, p50/p95/p99 request latency, per-hart slowdown, and queue occupancy. Estimate energy only with a named activity/cost model. Vary channel count while stating total bandwidth and storage changes; more channels are not a free architectural improvement.

Exit requires no timing violations, missed refresh deadlines, dropped/duplicated requests, wrong byte-mask effects, or starvation within the declared environment assumptions. The adversarial suite issues commands at each legal boundary and one cycle too early, checks simultaneous refresh pressure and queue saturation, and validates independent data reconstruction. A Linux workload is the final integration exercise after command-level closure, not a substitute for it.

## Evidence and assessment

Use the [source inventory](../../docs/sources.md) to distinguish normative specifications, research proposals, vendor disclosures, and measured inference. Complete the [stage verification plan](verification.md), [cumulative verification contract](../../docs/verification.md), [UVM workflow](../../docs/uvm.md), and [assessment gates](../../docs/assessment.md). Historical comparisons are mechanisms to study; this remains a RISC-V implementation.
