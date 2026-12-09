# CPU: a 28-stage RISC-V design curriculum

Build a small processor that you can explain cycle by cycle, then evolve it into speculative, vector, multicore, and research architectures. All authored processor RTL, architectural reference models, stimulus, monitors, assertions, and UVM components are **SystemVerilog**. Make and shell scripts run the tools; Verilator generates its own C++ simulation executable.

The sequence follows the project's **Comprehensive Architecture Map for the 28-CPU RISC-V SystemVerilog Curriculum**, with the accompanying architecture reports used to explain the mechanisms, their historical development, their limits, and the experiments that distinguish a useful design from a larger one.

## What is available

**CPU1 through CPU13 have executable SystemVerilog implementations and independent verification suites, each in its own folder.** CPU1 is the multicycle RV32I baseline. CPU2 adds a five-stage pipeline, forwarding, interlocks and precise recovery. CPU3 adds RV32M/C, blocking instruction/data caches and instruction synchronization. CPU4 adds M/U privilege, 16 PMP entries, precise traps/interrupts and a protected MCU platform with UART, GPIO, timer and DMA. CPU5 introduces RV64IMAFDC, M/S/U, Sv39 and a supervisor platform. CPU6 adds two coherent harts with private MSI caches and shared atomics. CPU7 adds real paired ALU commitment and a tagged BTB, bimodal/gshare prediction and checkpointed return stack. CPU8 introduces dynamic scheduling with one outstanding architectural writer. CPU9 adds tagged versions and data-in-ROB storage. CPU10 moves values into physical register files with explicit lifetime and recovery accounting. CPU11 adds speculative memory scheduling, byte forwarding and replay. CPU12 adds a four-wide decoupled frontend, FTQ ownership, prediction and instruction prefetching. CPU13 adds canonical LUI/ADDI fusion and a context-qualified decoded-operation cache.

**CPU11 and CPU12 have passed their finite curriculum graduation contracts.** Their original campaigns are preserved and extended with complete declared interaction products, exact checker controls, and fresh evidence bound to the reconstructed source. CPU11 also has bounded proofs of its actual memory and backend RTL; CPU12 has matched full-core frontend measurements. The [qualification method](docs/cpu11-cpu12-qualification.md) defines the scope. The [publication record](docs/cpu11-cpu12-publication.md) preserves the earlier source-loss history and distinguishes it from this newly executed qualification.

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

CPU13 also checks fusion activity separately in each of 16 smoke programs and rejects eight deliberate per-program omissions. These eight supplemental negatives are separate from its 751 canonical outcomes. The [design review](cores/cpu13/design-review.md) includes measured regressions and an annotated real formal witness. The [formal revalidation audit](cores/cpu13/verification/evidence/formal-revalidation/README.md) records acceptance of the original GitHub proof products for the current formal sources; those results were produced by the original job.

The UVM covergroup results are **68/68** for CPU1, **69/70** for CPU2, **62/80** for CPU3 and **53/102** for CPU4; CPU5–CPU10 retain their independently measured bins in the linked validation pages. The records retain unhit ordinary bins and distinguish them from the broader standalone/unit checks. Ignored and illegal bins are reported separately. These are defined UVM goals, not processor-correctness percentages or complete functional-cross/formal closure.

**CPU13 has completed its declared finite curriculum qualification.** Its [validation record](cores/cpu13/validation.md) records the full campaign, positive coverage, bounded proofs, supplemental fusion guards and source-bound aggregate gate.

**CPU14 has completed its declared finite curriculum qualification.** The six-wide qualified core integrates deterministic operand promises, banked/clustered delivery, bounded LSQ search, checked DTLB and data-cache ports, composed recovery, drained reset and transport-epoch recycling. Its [validation record](cores/cpu14/validation.md) binds 2,412 fresh positive executions, 207 exact checker negatives, complete native and inherited functional bins, bounded actual-RTL proofs and all fifteen original graduation obligations. The [annotated recovery trace](cores/cpu14/teaching-trace.md) explains actual accepted events. Earlier engineering waves remain reproducible; the qualification scope is finite and explicit.

**CPUs15–28 have individual lessons and verification suite specifications; their RTL and executable suites remain planned.** A plan is never recorded as a passing test. Requesting an unimplemented CPU through `make test CPU=N` fails explicitly. Exercising a named scenario does not establish every coverage bin or formal property in its graduation specification.

CPU5–CPU7 are executable learning milestones with explicit limits. The RV64 engine serializes major execution phases; CPU7 can commit two eligible ALU operations in one cycle but is not a fully overlapped two-IPC pipeline. The bit-vector FPU makes numerical semantics inspectable without a competitive area/timing claim. CPU6 deliberately implements a stronger SC memory order and checks that order independently. The supplied supervisor and two-hart workloads execute; a complete Linux userspace/SMP boot remains a separate graduation milestone. Read each CPU's contract before interpreting performance or completeness.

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
| `cores/cpuNN/rtl/` | RTL introduced at that stage; later CPUs reuse earlier modules explicitly |
| `cores/cpuNN/tb/` | Independent architectural extensions and standalone/unit/SoC tests |
| `cores/cpuNN/verification/uvm/` | The CPU's UVM classes, interfaces, monitors, assertions, coverage and tests |
| `cores/cpuNN/verification/` | Implementation contract, executable scenario mapping and recorded evidence |
| `cores/cpuNN/validation.md` | Measured results and remaining verification/qualification work |
| `cores/cpu04/firmware/`, `cores/cpu05/firmware/` | Executed platform demonstrations and source/image/DTB provenance |
| `cores/cpu05/verification/vectors/fp/` | Pinned independent FP golden inputs and upstream license notices |
| `cores/cpuNN/verification/sources.json` | Ordered executable contracts; CPU14 preserves separate wave and supplement manifests plus its complete inherited mapping |
| `shared/rtl/` | Reused RV32I decoder and ALU |
| `verification/` | Cross-curriculum verification policy and the 28-stage suite index |
| `docs/` | Getting started, architecture, history, verification and source interpretation |
| `curriculum/` | Stage and source provenance manifests |
| `tools/` | Reproducible bootstrap and regression orchestration |

The [source guide](docs/sources.md) records which supplied materials informed each topic and distinguishes normative ISA rules, public implementation evidence, historical mechanisms, and research proposals. The [PDF update audit](docs/source-pdf-update.md) compares all 21 newly attached PDF exports with the previously read source bodies and maps their CPU2 obligations. Original third-party PDFs are not mirrored in this repository.
