# CPU: a 28-stage RISC-V design curriculum

Build a small processor that you can explain cycle by cycle, then evolve it into speculative, vector, multicore, and research architectures. All authored processor RTL, architectural reference models, stimulus, monitors, assertions, and UVM components are **SystemVerilog**. Make and shell scripts run the tools; Verilator generates its own C++ simulation executable.

The sequence follows the project's **Comprehensive Architecture Map for the 28-CPU RISC-V SystemVerilog Curriculum**, with the accompanying architecture reports used to explain the mechanisms, their historical development, their limits, and the experiments that distinguish a useful design from a larger one.

## Independent builds for CPU1–27

Each [CPU folder](cores/) contains its RTL, testbenches, reference packages, UVM environment and ordered file lists. Copy one directory to build it on its own. CPU14 uses its own six-wide core and locally compiled components. Names such as `cpu11_csr` identify a block's origin in the lessons.

```sh
make bootstrap
make flat-check
make -C cores/cpu14 local-hardware
make boundary CPU=14
make isolated-uvm CPU=14
```

The [build and verification guide](docs/standalone.md) covers detached builds, CPU14's additional whole-core campaign, checked negative tests, coverage and the limits of RTL validation. CPU15 and CPU16 passed [kernel-only graduation](verification/cpu15-16-completion/README.md) on both guarded host widths. Use `make graduation CPU=15` and `make graduation CPU=16` to check the signed-off scope. CPU17 passed its finite two-hart contract through early Linux entry. CPU18 passed all three finite waves, including early Linux kernel entry and vector execution on 16 harts. CPU19 passed its standalone mesh, live retraining and coherent load tests plus two instrumented 32-hart Linux kernel entries. CPU20 passed its finite graduation checks with adaptive cache policies, live remapping under contention and two 32-hart early Linux boot orders on the CPU19 mesh.

| Stage | Current target | Run |
|---|---|---|
| [CPU15](cores/cpu15/standalone.md) | Four- and six-wide scalar core with value prediction, selective repair, runahead and warm-reset protection | `make regress CPU=15` |
| [CPU16](cores/cpu16/README.md) | Four- and six-wide out-of-order host with integer and FP vector arithmetic, banked writes and restartable translated memory | `make regress CPU=16` |
| [CPU17](cores/cpu17/README.md) | Two hardware threads with shared scalar and vector lanes, coherent on-chip RAM, per-hart runahead, [paired measurements](cores/cpu17/verification/workloads.csv) and [kernel-only SMP boots](cores/cpu17/validation.md) | `make graduation CPU=17` |
| [CPU18](cores/cpu18/README.md) | Eight SMT2 tiles with private L2 banks, distributed directories and [16-hart atomic, restart and kernel tests](cores/cpu18/validation.md) | `make report CPU=18` |
| [CPU19](cores/cpu19/README.md) | Sixteen SMT2 tiles on a 4×4 mesh, [coherent saturation, live retraining and 32-hart early Linux](cores/cpu19/validation.md) | `make report CPU=19` |
| [CPU20](cores/cpu20/README.md) | Four-way banks, bounded prefetch, dual page walkers, [32-hart remapping and early Linux results](cores/cpu20/validation.md) | `make report CPU=20` |
| [CPU21](cores/cpu21/README.md) | Multichannel DRAM with [64-hart coherence](cores/cpu21/validation.md) and [32-hart Sv39 remapping, live retraining and early Linux](cores/cpu21/graduation/README.md) | `make report CPU=21` |
| [CPU22](cores/cpu22/README.md) | Four-domain NUMA with [128-hart coherent execution, live migration and eight-hart Linux placement probes](cores/cpu22/validation.md) | `make report CPU=22` |
| [CPU23](cores/cpu23/README.md) | Nested translation, virtual interrupts, [Linux host and guest, coherent DMA and page reuse](cores/cpu23/validation.md) | `make report CPU=23` |
| [CPU24](cores/cpu24/README.md) | Mixed SMT profiles, [guest matrix DMA and coherent completion](cores/cpu24/sync/README.md) | `make report CPU=24` |
| [CPU25](cores/cpu25/README.md) | [Replay and retraining](cores/cpu25/sync/README.md) across the guest DMA and NUMA paths | `make report CPU=25` |
| [CPU26](cores/cpu26/README.md) | [Protected directories, scratchpad and service island](cores/cpu26/sync/README.md) with recovery checks | `make report CPU=26` |
| [CPU27](cores/cpu27/README.md) | [Single-die platform, eight-wide research core and 384/512-entry scheduling experiments](cores/cpu27/validation.md) | `make test CPU=27` |

### Reproducing CPU27

Run `make combined CPU=27` for the integrated RV64 instruction and translated-load test. Use `make graduation CPU=27` to verify the archived evidence and prerequisite chain. The [stage guide](cores/cpu27/README.md) lists kernel, UVM, manycore, SAT and ablation targets.

### Reproducing CPU24 through CPU26

The cumulative designs follow CPU22 → CPU23 → CPU24 → CPU25 → CPU26. Each stage owns its complete input set. For the last three stages, select `sync/rtl.f` from the CPU directory. The original parallel builds and measurements remain available alongside them. The current requirement ledgers are under `sync/`.

```sh
make graduation CPU=26
make hardware-check CPU=26
make sync-test CPU=26 LINUX_TAR=/path/to/linux-6.12.60.tar.xz JOBS=3
```

`graduation` checks archived results and prerequisite hashes. `sync-test` executes the cumulative processor, VM, handoff and early Linux cases. Use `GUEST_DIR=/path/to/guest/build` to reuse a pinned image. Each kernel run checks eight harts and stops after the kernel probes. The 64-tile check elaborates the hardware configuration.

Use `make report CPU=15`, `make report CPU=16`, `make report CPU=17`, `make report CPU=18`, `make report CPU=19`, `make report CPU=20`, `make report CPU=21`, `make report CPU=22` or `make report CPU=23` for a quick check of the
source-bound records. See [CPU15 results](cores/cpu15/standalone-validation.md),
[CPU16 results](cores/cpu16/validation.md), [CPU17 results](cores/cpu17/validation.md), [CPU18 results](cores/cpu18/validation.md), [CPU19 results](cores/cpu19/validation.md), [CPU20 results](cores/cpu20/validation.md), [CPU21 results](cores/cpu21/validation.md) and [CPU22 results](cores/cpu22/validation.md) for exact coverage and exclusions.
Use `make workloads CPU=16` for the scalar and vector loops. Run
`make wave3-check CPU=16` to validate the [CPU16 program and unit records](cores/cpu16/validation.md) without rebuilding.
Run `make wave3-check CPU=15` to audit the [CPU15 Wave 3 evidence](cores/cpu15/verification/final/README.md).

[Independent verification results](verification/standalone/README.md) retain the December 12 campaign's 2,450 positive UVM outcomes, 150 expected checker rejections and per-stage coverage.

### CPU1–10 verification backlog

The [CPU8 completion publication](verification/cpu08-completion/README.md) closes its final **three original requirements**: stage graduation, reduced formal qualification and external SBI/Linux qualification. CPU8 has **21 checked requirements and zero opens**, including all twelve mandatory scenarios. Its historical source and evidence records remain preserved.

The [CPU9 completion publication](verification/cpu09-completion/README.md) closes **all 21 original requirements, with zero CPU9 opens**. Final graduation (G007) binds all twelve mandatory scenarios, 57/57 native UVM bins, 5,184 simultaneous recovery products, six five-phase traces, complete reduced formal qualification (G008), and the source-bound two-hart OpenSBI/Linux execution (G009). The formal result validates all 57 original obligations using the unchanged backend and retains its explicit reduced geometry and fairness assumptions.

The [CPU10 completion report](verification/cpu10-completion/README.md) records **21 checked requirements and zero CPU10 opens**. G008 establishes reduced backend safety and conditional progress. G007 combines the formal results with 56 archived runs, all 57 native UVM bins, all twelve mandatory scenarios and the two-hart OpenSBI/Linux boot through checked userspace. The [CPU15 and CPU16 results](verification/cpu15-16-completion/README.md) close four more requirements. The remaining **13 open requirements** are all in CPU28.

The CPU8 publication adds exact full-width source-derived formal queries and focused RTL interaction tests, and revalidates the precise-fault lesson, separate scoreboard/head-stall measurements and actual two-hart Linux userspace run. The production RTL is unchanged. Every original title and required interaction is retained; completed archived simulations are reused with source and execution provenance. The formal scope, service assumptions, newly discovered coverage gaps and their resolution are documented in the linked report.

Earlier closures remain in the [nine-item CPU2/5/6/7 publication](verification/backlog6-nine/README.md), [ten-item publication](verification/backlog5-ten/README.md), and [first](verification/backlog/README.md), [second](verification/backlog2/README.md), [third](verification/backlog3/README.md) and [fourth](verification/backlog4/README.md) batches. CPU1–10 now have no open requirements in their current ledgers.

```sh
make backlog-check
make cpu10-completion-check
make graduation CPU=10
```

The publication gate checks committed raw evidence, current source fingerprints, original requirement transitions and damaged-evidence rejection tests. CPU10's publication verifies all 15,298 files in its fixed starting Git tree and the exact retained successful CPU9 publication, including that publication's earlier history. The CPU15/16 gate reconstructs the 15,767-file CPU10 merge tree before running that unchanged checker. Each CPU10 gate executes its current archive validator and negative controls with a 180-second deadline per command. Complete raw archive directories are bound before and after validation. Neither archived revalidation nor graduation needs a simulator or old build products. The existing GitHub Actions archived-evidence job runs the publication gate on pushes and pull requests. The linked reports give fresh-execution entry points and the exact scope of each campaign.

## Earlier validation records

The table summarizes earlier milestones. It predates the independent source trees and revised interrupt, retirement and cache logic. Re-run qualification against the selected revision before relying on any earlier result.

| Implemented stage | Executable campaign | Additional executable evidence |
|---|---|---|
| [CPU1](cores/cpu01/validation.md) | 31 scenarios × 4 timing/seed configurations; 40 RV32I categories | 10 positive UVM runs and one checker negative |
| [CPU2](cores/cpu02/validation.md) | 72 scenarios × 4 configurations; pipeline and RV32I checks | 14 positive UVM runs, two checker negatives and two detected RTL mutations |
| [CPU3](cores/cpu03/validation.md) | 78 scenarios × 4 configurations; 40 RV32I, 8 M and 26 C families | Exhaustive C decode, arithmetic/cache units, 18 positive UVM runs and two checker negatives |
| [CPU4](cores/cpu04/validation.md) | 42 protected-core scenarios × 4 configurations | 454 unit checks, three executed SoC firmware configurations, 12 positive UVM runs and three checker negatives |
| [CPU5](cores/cpu05/validation.md) | 23 RV64/FP/atomic/CSR programs × 4 configurations | Exhaustive RV64C decode; 17,856 external FP vectors and 34 semantic cases; L2/privilege/translation units; three M/S/U firmware runs; 18 positive UVM runs and two checker negatives |
| [CPU6](cores/cpu06/validation.md) | Actual two-hart M/S/U software, contended atomics, IPI and remote fences × 4 configurations | MSI ownership/error/atomic units under three timing configurations; 10 positive UVM runs and two checker negatives |
| [CPU7](cores/cpu07/validation.md) | 36 instruction/pairing/prediction/SMP scenarios × 4 configurations | 119,308 pairing checks, 14,236 predictor clock checks and 48 hint checks; 12 positive UVM runs and two checker negatives |
| [CPU8](cores/cpu08/validation.md) | 14 scheduling programs, 23 inherited ISA programs and actual two-hart software, each × 4 configurations | Independent scoreboard/MDU units; 32 positive UVM runs and two checker negatives |
| [CPU9](cores/cpu09/validation.md) | Same full-core scheduling/ISA/SMP workloads on the Tomasulo core | Four/eight-entry dependency-ledger units at three seeds; 32 positive UVM runs, two UVM and two targeted unit checker negatives |
| [CPU10](cores/cpu10/validation.md) | Same full-core scheduling/ISA/SMP workloads on the PRF core | 33/36-register integer/FP lifetime units at three seeds; 32 positive UVM runs, two UVM and two targeted unit checker negatives |
| [CPU11](cores/cpu11/validation.md) | 160 accepted outcomes across 17 build tiers: 145 positives and 15 exact negatives | 102 positive UVM databases; 95/95 ordinary bins; 3,420 finite matrix cells; eight bounded safety cases and 32 reached covers; 15 applicable graduation rows checked |
| [CPU12](cores/cpu12/validation.md) | 199 accepted outcomes across 29 build tiers: 181 positives and 18 exact negatives | 102 positive UVM databases; 126/126 ordinary bins; complete declared frontend/predictor/backend products; 384 matched full-core measurements; all 17 graduation rows checked |
| [CPU13](cores/cpu13/validation.md) | 751 accepted canonical outcomes across 35 build tiers: 694 positives and 57 exact negatives | 408 positive UVM databases; 134/134 ordinary bins; 11 finite matrices covering 5,592 cells; 416 measurements; 14 bounded safety cases and 84 covers; 12 applicable graduation rows checked, with V008 conditionally excluded |
| [CPU14](cores/cpu14/validation.md) | 2,412 fresh positives and 207 exact negatives; 751 inherited original contracts retained | 2,434 native ordinary bins and 144 per inherited profile; 21 bounded safety cases, 122 covers and 15 checked requirements |

CPU5–CPU7 are executable learning milestones with explicit limits. The RV64 engine serializes major execution phases; CPU7 can commit two eligible ALU operations in one cycle but is not a fully overlapped two-IPC pipeline. The bit-vector FPU makes numerical semantics inspectable without a competitive area/timing claim. CPU6 deliberately implements a stronger SC memory order and checks that order independently. The supplied supervisor and two-hart workloads execute. The separate [external OS qualification](verification/backlog6-nine/README.md) records configured OpenSBI/Linux runs through a minimal checked userspace workload; CPU6 and CPU7 additionally require execution and shared-memory synchronization on both harts. Read each CPU's contract before interpreting performance or completeness.

CPU8–CPU10 share a decoupled four-entry decoded buffer, real iterative multiply/divide execution, two ALU ports, a fair common result bus and precise dual retirement. Their backends implement three different dependency/storage mechanisms. Memory service remains conservative and head-only; speculative load/store scheduling begins with CPU11. The [three-stage comparison](docs/scheduling-stages.md) walks through the same program and explains register lifetime, recovery and measured execution.

The [verification guide](docs/verification.md) defines the common methodology. Each CPU owns its RTL, tests, UVM environment, contract and evidence in its own folder; the table links each measured validation record. CPU4 executes the included protected bare-metal firmware; an RTOS port remains a graduation exercise. ISA certification, formal closure and physical implementation require separate evidence.

## Start here

The pinned bootstrap supports glibc-based Linux x86_64, Python 3.12+ with pip, a C++ compiler with coroutine support, Make, curl, tar, and sha256sum. It installs project-local Verilator **5.054**, Z3 **4.15.4**, and Accellera **UVM 2020.3.2**. See [toolchain provenance and alternatives](docs/toolchain.md).

```sh
make bootstrap
make test CPU=1 SEED=1
make uvm CPU=1 TEST=cpu01_smoke_test SEED=1
make uvm CPU=1 TEST=cpu01_random_test SEED=42
make regress CPU=1
make coverage CPU=1

make test CPU=2 SEED=1
make uvm CPU=2 TEST=cpu02_hazard_test SEED=1
make regress CPU=2
make coverage CPU=2
make report CPU=2

make regress CPU=3
make coverage CPU=3
make report CPU=3
make regress CPU=4
make coverage CPU=4
make report CPU=4
make regress CPU=5
make coverage CPU=5
make report CPU=5
make regress CPU=6
make coverage CPU=6
make report CPU=6
make regress CPU=7
make coverage CPU=7
make report CPU=7
make regress CPU=8
make coverage CPU=8
make report CPU=8
make regress CPU=9
make coverage CPU=9
make report CPU=9
make regress CPU=10
make coverage CPU=10
make report CPU=10
# Execute, qualify and bind the complete finite CPU11/CPU12/CPU13 contracts.
make qualification CPU=11 JOBS=1
make qualification CPU=12 JOBS=1
make qualification CPU=13 JOBS=1 CPU13_WORKERS=2
# Revalidate existing local products, including proofs and raw coverage.
make graduation CPU=11
make graduation CPU=12
make graduation CPU=13
make regress-all

# Execute and independently recheck the complete finite CPU14 contract.
make bootstrap14 CPU=14
make bootstrap14-formal CPU=14
make qualification CPU=14 JOBS=1
make graduation CPU=14
# Reproduce the preserved integrated second wave and centralized first wave.
make wave2 CPU=14 JOBS=1
make wave1 CPU=14 JOBS=1
python3 tools/cpu14-wave1.py validate

# The same targets are available from a CPU's own folder.
make -C cores/cpu03 test SEED=42
make -C cores/cpu04 soc-test
make -C cores/cpu05 fp-test
make -C cores/cpu06 uvm TEST=cpu06_coherence_test SEED=42
make -C cores/cpu07 uvm TEST=cpu07_prediction_test SEED=42
make -C cores/cpu08 uvm TEST=cpu08_versions_test SEED=42
make -C cores/cpu09 unit-test
make -C cores/cpu10 uvm TEST=cpu10_pressure_test SEED=42
```

Read the [first lab](docs/start-here.md), then the [CPU1 lesson](cores/cpu01/README.md) and [CPU2 pipeline lesson](cores/cpu02/README.md). The validation pages identify which commands have recorded passing runs; listing a command does not claim coverage closure. `make plan CPU=16` prints the vector processor's verification specification. `make help` lists the supported commands.

## The curriculum

Every row is a distinct learning checkpoint. Later rows preserve earlier architectural contracts unless the lesson explicitly introduces a new configuration. A historical analogy supplies a mechanism to study; these are RISC-V designs, not replicas of an x86 or proprietary implementation.

| CPU | Design | Main technology change | Verification |
|---:|---|---|---|
| 1 | [Tiny multicycle RV32I](cores/cpu01/README.md) | One instruction, explicit state, precise terminal faults | [Suite](cores/cpu01/verification.md) |
| 2 | [Five-stage pipeline](cores/cpu02/README.md) | Overlap execution; forwarding, stalls, flushes | [Suite](cores/cpu02/verification.md) |
| 3 | [Cached RV32IMC](cores/cpu03/README.md) | Caches, variable instruction length, multiply/divide | [Suite](cores/cpu03/verification.md) |
| 4 | [Protected MCU SoC](cores/cpu04/README.md) | Privilege, protection, interrupts, peripherals | [Suite](cores/cpu04/verification.md) |
| 5 | [RV64 application processor](cores/cpu05/README.md) | Sv39, supervisor execution, an OS platform | [Suite](cores/cpu05/verification.md) |
| 6 | [Two-core coherent SMP](cores/cpu06/README.md) | Coherent private caches and atomic synchronization | [Suite](cores/cpu06/verification.md) |
| 7 | [Dual-issue in-order superscalar](cores/cpu07/README.md) | Pairing rules and multiple retirement lanes | [Suite](cores/cpu07/verification.md) |
| 8 | [Scoreboard dynamic scheduler](cores/cpu08/README.md) | Ready work can bypass stalled work | [Suite](cores/cpu08/verification.md) |
| 9 | [Tomasulo + ROB](cores/cpu09/README.md) | Tagged operands and precise ordered commitment | [Suite](cores/cpu09/verification.md) |
| 10 | [Explicit physical-register OoO](cores/cpu10/README.md) | Rename maps, free lists, register lifetime | [Suite](cores/cpu10/verification.md) |
| 11 | [Memory-speculative OoO](cores/cpu11/README.md) | LSQ forwarding, disambiguation, replay | [Suite](cores/cpu11/verification.md) |
| 12 | [Four-wide decoupled frontend](cores/cpu12/README.md) | Prediction, fetch queues, redirect recovery | [Suite](cores/cpu12/verification.md) |
| 13 | [Fusion + decoded-operation cache](cores/cpu13/README.md) | Reuse decoded work while preserving ISA boundaries | [Suite](cores/cpu13/verification.md) |
| 14 | [Six-wide scalable backend](cores/cpu14/README.md) | Banked scheduling, registers, operand delivery | [Suite](cores/cpu14/verification.md) |
| 15 | [Value prediction + runahead](cores/cpu15/README.md) | Speculate on values and use stalled time to prefetch | [Suite](cores/cpu15/verification.md) |
| 16 | [RVV vector processor](cores/cpu16/README.md) | Vector architectural state and lane execution | [Suite](cores/cpu16/verification.md) |
| 17 | [SMT2 vector OoO](cores/cpu17/README.md) | Two hardware threads share execution resources | [Suite](cores/cpu17/verification.md) |
| 18 | [Eight-core directory-coherent system](cores/cpu18/README.md) | Distributed ownership and sharer tracking | [Suite](cores/cpu18/verification.md) |
| 19 | [Sixteen-core mesh manycore](cores/cpu19/README.md) | Routed traffic, virtual channels, deadlock reasoning | [Suite](cores/cpu19/verification.md) |
| 20 | [Adaptive cache/prefetch/translation hierarchy](cores/cpu20/README.md) | Coordinate admission, replacement, prefetch, TLBs | [Suite](cores/cpu20/verification.md) |
| 21 | [Multichannel DRAM processor](cores/cpu21/README.md) | Timing legality, locality, fairness, refresh | [Suite](cores/cpu21/verification.md) |
| 22 | [Hierarchical coherent NUMA](cores/cpu22/README.md) | Locality and ownership across memory domains | [Suite](cores/cpu22/verification.md) |
| 23 | [Virtualized server platform](cores/cpu23/README.md) | Guest translation, interrupt delivery, I/O isolation | [Suite](cores/cpu23/verification.md) |
| 24 | [Heterogeneous CPU + matrix system](cores/cpu24/README.md) | Compatible migration and accelerator integration | [Suite](cores/cpu24/verification.md) |
| 25 | [Chiplet and tiered-memory system](cores/cpu25/README.md) | Latency domains, links, retries, memory tiers | [Suite](cores/cpu25/verification.md) |
| 26 | [Integrated security, RAS and serviceability](cores/cpu26/README.md) | Isolation, fault containment, recovery, observability | [Suite](cores/cpu26/verification.md) |
| 27 | [Frontier large-window processor](cores/cpu27/README.md) | Scale useful concurrency within physical limits | [Suite](cores/cpu27/verification.md) |
| 28 | [Workload-specialized research manycore](cores/cpu28/README.md) | Measure workloads and defend specialization choices | [Suite](cores/cpu28/verification.md) |

The [machine-readable curriculum](curriculum/cpus.json) records implementation status. The [architecture contracts](docs/architecture.md) explain what must survive each transition; the [history guide](docs/history.md) connects inventions to the bottlenecks they address.

## How to learn from a stage

1. **Explain the pressure.** Identify the dependency, latency, capacity, or wiring limit in the preceding design.
2. **Predict a trace.** Work through a short instruction sequence before simulation. Predict which instructions wait, execute, squash, and retire.
3. **Build the mechanism.** Keep architectural state separate from speculative state. Write the invariant alongside the state that owns it.
4. **Try to break it.** Run directed boundary cases, constrained random interactions, reset/fault tests, assertions, and an independent checker.
5. **Measure the tradeoff.** Use an unchanged baseline and report workload, configuration, seeds, instruction count, cycles, and the mechanism's costs.
6. **Teach it back.** Submit a waveform explanation, a counterexample caught by the checker, and a reasoned account of where the new design loses.

Use the [assessment rubric](docs/assessment.md). Bigger queues and wider issue are experiments, not automatic improvements.

## Repository map

| Path | Purpose |
|---|---|
| `cores/cpuNN/README.md` | The CPU's lesson and implementation guide |
| `cores/cpuNN/rtl/` | All RTL required by the stage, including local copies of earlier building blocks |
| `cores/cpuNN/tb/` | Independent architectural extensions and standalone/unit/SoC tests |
| `cores/cpuNN/verification/uvm/` | The CPU's UVM classes, interfaces, monitors, assertions, coverage and tests |
| `cores/cpuNN/verification/` | Implementation contract, executable scenario mapping and recorded evidence |
| `cores/cpuNN/validation.md` | Measured results and remaining verification/qualification work |
| `cores/cpu04/firmware/`, `cores/cpu05/firmware/` | Executed platform demonstrations and source/image/DTB provenance |
| `cores/cpu05/verification/vectors/fp/` | Pinned independent FP golden inputs and upstream license notices |
| `cores/cpuNN/verification/sources.json` | Ordered executable contracts; CPU14 preserves separate wave and supplement manifests plus its complete inherited mapping |
| `shared/rtl/` | Original RV32I teaching examples, outside the CPU1–14 build lists |
| `verification/` | Cross-curriculum verification policy and the 28-stage suite index |
| `docs/` | Getting started, architecture, history, verification and source interpretation |
| `curriculum/` | Stage and source provenance manifests |
| `tools/` | Reproducible bootstrap and regression orchestration |

The [source guide](docs/sources.md) records which supplied materials informed each topic and distinguishes normative ISA rules, public implementation evidence, historical mechanisms, and research proposals. The [PDF update audit](docs/source-pdf-update.md) compares all 21 newly attached PDF exports with the previously read source bodies and maps their CPU2 obligations. Original third-party PDFs are not mirrored in this repository.
