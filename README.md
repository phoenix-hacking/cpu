# CPU: a 28-stage RISC-V design curriculum

Build a small processor that you can explain cycle by cycle, then evolve it into speculative, vector, multicore, and research architectures. All authored processor RTL, architectural reference models, stimulus, monitors, assertions, and UVM components are **SystemVerilog**. Make and shell scripts run the tools; Verilator generates its own C++ simulation executable.

The sequence follows the project's **Comprehensive Architecture Map for the 28-CPU RISC-V SystemVerilog Curriculum**, with the accompanying architecture reports used to explain the mechanisms, their historical development, their limits, and the experiments that distinguish a useful design from a larger one.

## What is available

**CPU1 and CPU2 are implemented, with recorded passing standalone and UVM campaigns.** CPU1 is the multicycle RV32I baseline; CPU2 adds a five-stage pipeline, operand forwarding, load-use interlocks, precise terminal faults, and cancellation of wrong-path fetches. Both use the independent SystemVerilog architectural reference model on the pinned Verilator toolchain.

CPU2's fourteen positive UVM runs completed **188 programs and 8,304 checked retirements**. Both intentional checker failures were detected, as were two isolated RTL mutations. The positive campaign hit **69 of 70 defined UVM covergroup bins**; AUIPC remains an open UVM bin despite being checked by the standalone 40-operation suite. Complete functional-cross coverage and formal closure are not claimed.

**CPUs3–28 have individual lessons and verification suite specifications; their RTL and executable suites remain planned.** A plan is never recorded as a passing test. Requesting an unimplemented CPU through `make test CPU=N` fails explicitly. Exercising a named scenario does not establish every coverage bin or formal property in its graduation specification.

The [verification guide](docs/verification.md) defines the common methodology, and every stage links its own named scenarios, checkers, assertions, coverage requirements, and exit criteria. Current execution evidence is separated into [CPU1 validation](docs/validation.md) and [CPU2 validation](docs/cpu02-validation.md), with [machine-readable CPU2 evidence](verification/evidence/cpu02.json). No stage is labelled ISA-certified, formally proven, physically implemented, or performance competitive on the basis of these simulations.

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
make regress-all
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
| `cores/cpuNN/` | A lesson and stage-specific verification specification |
| `rtl/` | Implemented CPU1/CPU2 cores and shared RV32I decoder/ALU |
| `tb/` | Independent RV32I model and standalone CPU1/CPU2 regressions |
| `verification/uvm/` | Real UVM classes, interfaces, monitors, coverage, and tests |
| `verification/cpu01-contract.md`, `verification/cpu02-contract.md` | Each implemented core's memory, reset, trap, retirement and observation contract |
| `docs/` | Getting started, architecture, history, verification, evidence, source interpretation |
| `curriculum/` | Stage and source provenance manifests |
| `tools/` | Reproducible bootstrap and regression orchestration |

The [source guide](docs/sources.md) records which supplied materials informed each topic and distinguishes normative ISA rules, public implementation evidence, historical mechanisms, and research proposals. The [PDF update audit](docs/source-pdf-update.md) compares all 21 newly attached PDF exports with the previously read source bodies and maps their CPU2 obligations. Original third-party PDFs are not mirrored in this repository.
