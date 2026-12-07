# Working with the UVM environments

Read [the methodology](verification.md) for the verification argument. CPU1–CPU12 have implemented RTL, standalone tests, and UVM environments. Consult the separate [CPU1](../cores/cpu01/validation.md), [CPU2](../cores/cpu02/validation.md), [CPU3](../cores/cpu03/validation.md), and [CPU4](../cores/cpu04/validation.md) records for measured results and remaining obligations. CPU5 adds RV64/FP/translation, CPU6 adds coherent two-hart checking, and CPU7 adds paired retirement and predictor context. CPU11 and CPU12 are [recovered implementation checkpoints with open graduation requirements](cpu11-cpu12-publication.md). CPUs13–28 have planned suites. A runnable environment is not a claim that every planned coverage cross is closed.

## Source layout

| File | Responsibility |
|---|---|
| `cores/cpuNN/verification/uvm/` | Each CPU's interfaces, environment packages, sequences, monitors, coverage, and top; `NN` is 01–12 |
| `cores/cpu01/verification/uvm/cpu01_program_pkg.sv` | Shared RV32I stimulus instruction encoders |
| `cores/cpu01/tb/cpu01_ref_pkg.sv` | Independent RV32I interpreter used by CPU1 and CPU2 |
| `cores/cpu03/tb/cpu03_ref_pkg.sv` | Independent byte-addressed RV32IMC/Zifencei interpreter and compressed expansion |
| `cores/cpu04/tb/cpu04_ref_pkg.sv` | Privileged reference extending CPU3 with CSR, PMP, trap, return, and interrupt semantics |
| `cores/cpu01/rtl/cpu01_pkg.sv`, `cores/cpu02/rtl/cpu02_pkg.sv` | Architectural retirement type and CPU2 pipeline debug type, respectively |
| `cores/cpu03/rtl/cpu03_pkg.sv`, `cores/cpu04/rtl/cpu04_pkg.sv` | Cache/permission/privilege observations and CPU4 architectural state types |
| `tools/run-uvm.sh`, `tools/evidence.py` | Seed selection, strict result validation, expected-failure policy, and source/binary/run provenance |

The package keeps the initial course environment readable in one place. Split components into separate include files when a real reuse boundary emerges; a directory full of empty class shells teaches less than a complete small environment.

## CPU1 transaction flow

A `cpu01_case` contains a word image, memory delays, fault configuration, reset behavior, and a minimum checked-event requirement. The sequence randomizes supported fields and builds a legal instruction skeleton or a targeted fault program. A randomization failure is fatal.

The driver loads its memory, resets the core, publishes the case to the scoreboard, and services the ready/valid interface. The scoreboard loads a different memory inside the reference model. Completed bus transactions and retirement records arrive through separate analysis ports. The scoreboard checks architectural meaning and externally observed traffic. Coverage subscribers sample these observations independently of pass/fail comparison.

The passive bus monitor belongs to the agent even when the agent is passive. At the current top level an active agent is required to provide memory. A later SoC can reuse a passive monitor against an existing fabric, provided its interface and cancellation contract match.

CPU1 changes driver inputs on falling edges, observes bus transfers on rising edges and samples retirement after nonblocking updates. Its multicycle core permits one outstanding transaction on its unified port. These assumptions are part of the [CPU1 contract](../cores/cpu01/verification/contract.md).

## CPU2 transaction flow and identity

CPU2 overlaps instructions and has separate instruction and data ports. Its environment adds two one-credit passive bus monitors and a pipeline monitor. The [CPU2 contract](../cores/cpu02/verification/contract.md) defines transfers, stage identity, reset and cancellation.

At case start, the scoreboard runs the independent interpreter over the bounded program and configured faults to construct expected retirement and data-access queues. The reference does not use the DUT's forwarding or stage-control decisions. A separate immutable fetch image supplies instruction-response expectations. The memory driver has its own byte array; at completed-case boundaries every driver-memory byte is compared with the reference's final expected state.

The data monitor publishes a transaction **when a request is accepted**, before its response. The scoreboard compares address, direction, byte mask and store data with the next independently authorized architectural access. This catches a wrong-path store at acceptance, even if a later overwrite would hide it in final memory. Its response must discharge the same obligation with the expected data or error. Permission is not derived from the DUT's `store_authorized` debug signal.

The instruction monitor independently assigns an increasing ID to each accepted fetch and records its PC. The scoreboard associates the response with that owner and checks bytes against the immutable image. Every IF-to-ID admission must match an accepted, completed, undiscarded fetch's ID, PC and instruction word; a fetch error produces the contract's zero instruction word. Merely checking the data value is insufficient when several addresses contain identical instructions.

Pipeline observations maintain admitted and killed instruction-ID ledgers. Redirects and discarded fetches mark younger work invalid; retirement must match the next architectural event and an admitted, live ID with the correct PC. Retired IDs increase strictly. A terminal fault also kills admitted younger work. Speculative fetches can complete without retiring, but each still needs a valid request/response owner.

Both bus monitors process an **old response before a same-edge new request**. This frees the previous transaction's credit before allocating its replacement and prevents an old response from answering a new address. Both check accepted/responded/canceled accounting and zero outstanding work at completed-case boundaries.

### CPU2 sampling order

1. On the falling edge, the driver updates response valid/data/error inputs and initially deasserts request-ready.
2. It waits `#1` in the `1ns/1ps` environment before selecting request-ready, allowing response-dependent combinational request presentation to settle within the low clock phase.
3. Rising-edge passive monitors sample actual bus transfers and the pipeline state before the DUT's nonblocking updates.
4. The retirement monitor saves pre-edge `wb_fire` and `wb_seq`, waits `#1` after that rising edge, and pairs the registered retirement record with the saved WB ID.

This pairing matters when a new instruction replaces WB contents on the same edge. A future clocking-block implementation must preserve equivalent semantics and retest simultaneous events. Held-stage assertions preserve ID/EX/MEM instruction identity; EX operands may refresh from the correct older WB producer while the instruction is held.

## CPU3: architectural memory and physical cache traffic

CPU3 retains independent instruction and data agents, but cache-line traffic cannot be equated with instruction retirement. One architectural load can cause four refill reads; one dirty victim can cause four writes long after its originating store retired. Instruction data can also change after a correctly ordered self-modifying-code sequence. The immutable instruction image used by CPU2 is therefore replaced by separately maintained architectural and physical memories.

The reference interprets each retired instruction using its own byte memory. It preserves original 16-bit encodings, two-byte links, halfword-aligned 32-bit instructions, and the original PC of a split instruction. Its compressed expansion and M arithmetic do not call the DUT's decoder or execution functions. The bus driver owns a different physical memory, and the scoreboard has a separate physical-memory prediction. Only successful completed external writes update physical bytes; architectural stores can remain dirty in the cache.

At accepted RAM writeback requests, the scoreboard requires a retired dirty owner, a full-word writeback mask, and data equal to the independently computed architectural bytes. This check happens before the endpoint applies the write. A four-word completion ledger tracks the whole writeback; a failed beat does not create a successful completion. At program completion, an explicit FENCE.I epilogue permits comparison of physical backing bytes with architectural bytes. Without that epilogue, a terminal CPU3 trap is not a cache-clean operation.

Uncached traffic is checked separately. Successful external device writes must equal the number of retired device stores, and completed byte contents must match. The standalone CPU3 bench also uses an independently precomputed queue to authorize each uncached request at acceptance. These are complementary checks: a final checksum alone would not reveal a duplicated side effect that happened to write the same value twice.

The passive cache monitor observes miss ownership, accepted invalidation, and installation. The scoreboard keeps its own generation and a four-bit refill ledger per port. A miss creates an owner; successful aligned response beats populate the ledger; an error invalidates that obligation. Installation requires all four successful beats and the current generation. An invalidation cannot accept an outstanding refill owner. The monitor samples the cache event before the edge, then publishes it after the bus response analysis, so installation cannot be checked before its last response has been accounted for.

`cpu03_stale_refill_mutation_test` is a controlled checker negative. After a real invalidation has advanced the I-cache generation, its monitor override assigns an old generation to a subsequently observed install. The required failure is `CPU03_REFILL_OWNER`. It does not claim the production RTL actually generated a stale refill. `cpu03_mutation_test` instead changes a compressed instruction's observed next PC by two bytes and must fail with `CPU03_DIFF`.

CPU3's positive classes are `cpu03_smoke_test`, `cpu03_random_test`, `cpu03_muldiv_test`, `cpu03_compressed_test`, `cpu03_cache_test`, `cpu03_selfmod_test`, `cpu03_fault_test`, `cpu03_reset_test`, and `cpu03_latency_test`. Each campaign randomizes bounded operands and request/response delays. Its compressed UVM programs exercise a subset of the 26 families. The whole-core standalone suite executes all 26, while the unit suite independently checks all 49,152 compressed-quadrant halfwords. Those different scopes remain visible in coverage and validation reports.

The [recorded CPU3 campaign](../cores/cpu03/validation.md) passed 18 positive runs, completed 142 programs, and compared 6,134 architectural events. Both checker negatives produced their intended rejection. Its successful databases hit 62/80 ordinary functional bins, including 10/26 compressed-family bins; the 18 open goals remain named in the report.

## CPU4: architectural time, privilege, interrupts, and debug

CPU4 specializes the cached-core environment through factory overrides and adds a dedicated architectural-state monitor. Its reference is a `cpu04_reference` object; it independently computes CSR legality, WARL behavior, PMP permissions, trap stack, return state, and interrupt priority. Sharing the retirement and CSR-state transport types does not share execution semantics with the DUT.

At each active rising edge, the reference receives the testbench-driven time and interrupt inputs and saves pre-edge counter values. After the DUT's nonblocking updates, the retirement monitor steps the reference or requests an independently eligible interrupt event. The CSR monitor then compares the entire architectural snapshot, including cycles without retirement. An explicit cycle/retirement-counter write uses the independently saved old half and overrides the implicit increment. The checker never uses a DUT CSR read result as its expected value.

The monitor identifies an interrupt-entry event, but the oracle chooses its cause from its own pending/enabled state and privilege. It checks the boundary PC, vector, absence of ordinary instruction effects, and status stack. Directed standalone cases additionally cover an older synchronous fault winning over IRQ, an older CSR disabling MIE before entry, and WFI wake with global MIE disabled. The UVM interrupt sequence supplies independently scheduled external levels; the SoC companion tests the actual timer and synchronized device path.

CPU4 checks transaction identities to reject duplicate or skipped device observations, applies its independent PMP oracle before accepted side-effecting requests, and retains the CPU3 dirty-owner check for cached RAM writebacks. A legal sub-line PMP demand can bypass allocation; its store must be classified separately from a dirty cached line. Whole-line permission determines that classification. Actual UART, timer, GPIO, DMA, and fabric behavior is exercised by the unit/SoC suites rather than replaced by the UVM core fixture's deterministic device bytes.

The boundary-debug sequence requests halt, observes quiescence, asks for one step, requires exactly one architectural event, and resumes to the declared program endpoint. Reset scenarios cancel the core and both memory endpoints together and start a fresh reference epoch. Neither interface is a claim of standard RISC-V Debug transport or independently surviving reset domains.

CPU4's positive classes are `cpu04_smoke_test`, `cpu04_csr_test`, `cpu04_pmp_test`, `cpu04_interrupt_test`, `cpu04_debug_test`, and `cpu04_reset_test`. PMP variants include machine and user execution, a protected store, a user privileged-CSR fault, ECALL, and MRET. Its checker negatives require `CPU04_DIFF`, `CPU04_DENIED_STORE`, or `CPU04_MMIO_OWNER`, respectively. These negatives corrupt monitored observations through factory overrides; they are not actual RTL mutation experiments.

The [recorded CPU4 campaign](../cores/cpu04/validation.md) passed 12 positive runs, completed 42 programs, compared 1,210 architectural events, and performed 175,293 complete CSR-state comparisons. All three intended checker rejections were observed. The denied-store negative has four fatal records with the same intended ID at the same simulation time: Verilator defers `$finish` until the current procedure returns. The runner reports one distinct intended failure and three deferred-finish repeats explicitly; unrelated IDs, different times, errors, or a completed positive summary still fail the negative-test gate.

Synthetic fetch-error and interrupt entries contain no ordinary instruction. They must not earn a compressed-family hit merely because their trace uses `insn=0`; only legal decoded compressed instructions contribute to those family bins. Coverage reports keep unhit trap/operand/timing bins visible instead of treating the presence of a test class as closure.

CPU4 hits 53/102 ordinary functional bins: 37/80 in the inherited cached-core source and 16/22 in the privileged source. Reports retain serialized ignored and illegal bins separately, exclude them from coverage goals, and reject a hit illegal bin. This distinction prevents an ignored non-M instruction or an intentionally forbidden privilege mode from becoming a misleading uncovered goal. See the validation record for the actual open instruction, trap, lane, and cache-action bins.

## CPU5–CPU7: RV64, coherent ownership and paired retirement

These stages compile the same pinned Accellera UVM package as the earlier CPUs. The environments contain actual sequence items, constrained sequences, sequencers, drivers, passive monitors, analysis connections, scoreboards, covergroups and phase objections. They do not replace `run_test()` with a module that merely prints a UVM-looking summary.

CPU5 has separate stimulus-memory and architectural-memory objects. Its monitor publishes accepted core requests, matched responses, physical writebacks and retirement. The independent RV64 model checks integer/C decoding, memory, CSR and trap behavior; the independently sourced FP corpus supplies arithmetic expectations. Expected terminal PC/cause and nonzero comparisons are mandatory. Reset must overlap accepted external memory work, cancel both endpoints and restart a checked program. The [FP oracle guide](../cores/cpu05/verification/fp-oracle.md) explicitly bounds general arithmetic checking to known external vectors.

CPU6 separates **protocol campaigns** from **executed two-hart programs** within its UVM environment. The protocol driver stresses ownership transfers, invalidation, atomics, held snoops/responses, errors and reset directly. A separate coherent byte ledger predicts values and reservations. Private cache observations are checked against that ledger and against each other; duplicate writable ownership fails even when a program's final checksum happens to be right. Program mode runs real M/S/U code on both CPU RTL instances. Per-hart architectural models share an independently maintained architectural memory, while serialization tickets connect each retired memory instruction to its coherent event. Protocol-only tests legitimately report zero retired instructions and must instead prove nonzero checked coherence work.

CPU7's UVM driver uses the same SV program/memory harness as its standalone bench, with the standalone campaign and its internal architectural/protocol checking disabled. Passive observations feed class scoreboards for each retirement lane, coherent bytes, pairing legality and predictor context. A two-lane event is interpreted in program order; the second instruction sees the first instruction's architectural state. Pairing rules still prohibit unsupported dependencies. Saved gshare indices/history and prediction tokens have separate checks, so a correct eventual target cannot conceal training the wrong counter. Reset discards the old instruction/prediction epoch before the next program starts.

| CPU | Positive classes (prefix `cpuNN_`, suffix `_test`) | Required checker negatives |
|---|---|---|
| 5 | `smoke`, `integer`, `atomic`, `compressed`, `fp`, `csr`, `memory`, `fault`, `reset` | `CPU05_WORD_EXT`, `CPU05_FP_ROUND` |
| 6 | `smoke`, `coherence`, `atomic`, `latency`, `reset` | `CPU06_DIRTY_VALUE`, `CPU06_PERMISSION` |
| 7 | `smoke`, `pairing`, `prediction`, `memory`, `fault`, `reset` | `CPU07_DIFF`, `CPU07_PREDICTOR_CONTEXT` |

Every positive class runs at seeds 1 and 42. `tools/advanced.py` reads each CPU's `verification/sources.json`, checks exact positive/negative report records and rejects empty campaigns. Its reports validate the full required standalone/unit/platform/UVM set. Only successful source-bound UVM databases contribute functional coverage; ignored/illegal bins are distinguished, and an illegal-bin hit fails the campaign. The CPU-local validation pages retain open ordinary goals instead of claiming coverage closure from test-class names.

The intentionally serialized CPU5 engine and CPU6 fabric make initial ownership arguments tractable. Their stronger ordering is documented as an implementation choice. The curriculum's later out-of-order and weak-memory stages need additional independent event-order reasoning; these initial scoreboards must not silently impose SC on a design meant to expose weaker legal outcomes.

## Reproduce a run

```sh
make uvm CPU=1 TEST=cpu01_random_test SEED=42
make uvm CPU=2 TEST=cpu02_hazard_test SEED=42
make uvm CPU=3 TEST=cpu03_selfmod_test SEED=42
make uvm CPU=4 TEST=cpu04_pmp_test SEED=42
make regress CPU=3
make coverage CPU=3
make report CPU=3
make regress CPU=4
make coverage CPU=4
make report CPU=4
```

`CPU=1` is the default. `uvm-regress` runs the selected CPU's positive classes at seeds 1 and 42, then its expected-failure checker classes. `report` requires the complete selected-core campaign rather than only UVM: CPU2 includes RTL mutations, CPU3 includes its unit suite, and CPU4 includes both units and the three-configuration SoC firmware campaign. `make regress-all` executes CPU1–CPU12 regressions serially.

| Artifact | CPU1 | CPU2–CPU12 (`cpuNN`) |
|---|---|---|
| Simulator | `build/uvm/cpu01_uvm` | `build/cpuNN/uvm/cpuNN_uvm` |
| Logs and generated summary | `build/results/` | `build/cpuNN/results/` |
| Successful per-run coverage | `build/coverage/` | `build/cpuNN/coverage/` |
| Merged database | `build/coverage-merged.dat` | `build/cpuNN/coverage-merged.dat` |
| Annotated sources | `build/coverage-annotated/` | `build/cpuNN/coverage-annotated/` |

The seed is passed through Verilator's runtime random-seed control. Constraint solving uses Z3 selected by `VERILATOR_SOLVER`.

Use a recorded seed with the same source and toolchain to reproduce a run. A code change can legitimately change the random stream because object construction and randomization ordering are part of the test. Record the generated operands/delays or preserve the old revision when minimizing a failure.

Build and run sidecars bind source inputs, simulator binary, runner scripts, logs and successful coverage databases by SHA-256. The runners, report and coverage merge reject stale or mixed identities. An existing executable without a build manifest requires a clean rebuild; do not create replacement metadata merely to bypass a mismatch. See [toolchain.md](toolchain.md) for the build lifecycle.

CPU2's positive classes are `cpu02_smoke_test`, `cpu02_random_test`, `cpu02_hazard_test`, `cpu02_redirect_test`, `cpu02_fault_test`, `cpu02_reset_test` and `cpu02_latency_test`. `uvm-regress` selects each at seeds1 and42. CPU1 retains its smoke/random/fault/reset/latency classes. Neither random class is an unrestricted arbitrary-program generator; CPU2's UVM random test is also not the paired-image metamorphic experiment specified by CPU02-V011, which the standalone suite supplies separately.

CPU2 runs two checker negatives. `cpu02_mutation_test` corrupts an observed register result and must produce `CPU02_DIFF`. `cpu02_fetch_identity_mutation_test` misreports the first fetch address by four bytes between identical NOPs and must produce `CPU02_FETCH_OWNER`. The runner requires the intended single fatal and excludes both databases from merged successful coverage. `make rtl-mutation CPU=2` separately builds isolated forwarding-priority and kill-versus-stall defects; those exercise DUT-error detection rather than monitor corruption.

The recorded CPU2 campaign passed all fourteen positive runs, completing 188 programs and comparing 8,304 retirements; both checker negatives were detected. Its positive databases hit 69 of 70 defined covergroup bins. `retire_cg.operation.auipc` remains open in UVM even though the standalone suite checks AUIPC. That result does not establish all planned functional crosses, formal properties or RTL code-coverage closure.

## Add a useful test

Start with the relevant `CPUxx-Vxxx` scenario in the stage specification. Decide what observable failure would violate it. Write the independent check before increasing random traffic. Add directed stimulus that reaches the corner, then randomize the surrounding timing and competing events.

For example, a byte-forwarding test should specify which older store supplies each byte. Checking only the final loaded word can miss an illegal younger source when values happen to match. Vary each source byte distinctly, delay addresses and data independently, and combine overlap with a squash.

For a reset test, state which domain resets, which work is canceled, which work survives, and how stale responses are identified. Count accepted, completed, and canceled work. Do not merely reset the expected queue and hope late traffic disappears.

## Extend to another CPU

Create that core's synthesizable top, trace adapter, bus agents and independent semantic extensions inside its own `cores/cpuNN/` folder. Reuse architectural checks when their contract is unchanged and add the new stage's microarchitectural monitors. Keep shared dependencies explicit in the build; CPU4 reuses CPU3's engine and reference base rather than copying them. Retain the CPU1–CPU12 regressions as later stages grow. CPUs13–28 specifications are work to implement, not empty runnable pass tests.

For superscalar retirement, sort valid lanes by architectural order and detect duplicate/missing events before stepping the reference. For SMT, allocate a reference context per hart and preserve shared-memory semantics through a separate ordering checker. For vector retirement, define how multi-element effects are serialized for comparison before implementing the monitor.

CPU4 has an independently authored architectural CSR model and device observers; it does not claim a generated UVM RAL model merely because the library supplies register classes. A future RAL layer must specify access policy, side effects, and concurrent hardware updates. A future coherence agent must likewise model legal response ordering independently from the implementation.

## Capability and build decisions

The flow uses official Accellera UVM 2020.3.2 with `UVM_NO_DPI`. Authored RTL, architectural models, stimulus classes, monitors, assertions, and scoreboards are SystemVerilog. CPU4's assembly firmware and its Python image-construction utility are external workload assets; Python/shell also orchestrate builds and record evidence. No custom C/C++ harness or DPI architectural model is required. Verilator's generated C++ and the solver are build/runtime tools. The library emits `NO_DPI_USED` and `NO_VISIT_CHECK` notices because DPI and regex-based component-name checking are disabled; those two warning IDs are explicitly allowed. Unexpected UVM warnings fail normal runs.

The default generated-code build uses small compilation groups and two compiler jobs, with optimization reduced for UVM build memory. `JOBS=1` further reduces concurrent compiler memory. The fast RTL regression retains strict `-Wall`; the full UVM compilation suppresses library lint/style warnings. A dedicated RTL lint target prevents that library policy from hiding synthesizable-core warnings.

The framework deliberately uses a documented subset of supported UVM/SV features. It does not claim complete simulator-independent UVM or SystemVerilog compliance. Changes to assertions, functional coverage, factory behavior, or randomization should include a small executable check of the exact feature before being used as a new gate.

## CPU8–CPU10: check dynamic versions at multiple boundaries

The scheduling stages use genuine Accellera UVM classes on the pinned Verilator toolchain. Each stage owns its DUT/top and test classes; the shared environment contains constrained program items, sequencer/driver handshakes, an active randomized memory BFM, passive bus/backend/retirement observations, analysis connections, objections, watchdogs, covergroups and exact expected-failure tests. Processor/reference/checker semantics remain SystemVerilog.

One architectural comparison at retirement is insufficient to explain an out-of-order design. The environment independently reconstructs the youngest live producer of each accepted source, checks its captured identity and readiness at issue, tracks accepted result ownership and branch squash, and requires ordered retirement. The independent ISA interpreter decodes actual program bytes separately. Unit ledgers supply stronger direct control over completion permutations and physical-register pressure, while complete single-/two-hart software checks integration.

The memory checker separates authorized service from retirement. It clones the independent architectural state and a private byte memory to predict a head store, LR/SC or AMO, compares the accepted request, and updates a separate visibility ledger after a successful response. It does not advance the live retirement model early. This matters when `commit_ready_i` stalls a trace after the head effect is already visible.

Covergroups sample execution ports, occupancy, dispatch and retirement width, result contention, source namespace/readiness and ISA behavior. The integer/FP × committed/pending-source cross is explicit. Nonvacuity gates require work in the selected pressure/recovery/reset tests. Ordinary unhit bins remain visible; illegal hits reject a positive run, and negative runs never contribute to merged coverage.

The CPU9/10 unit suites also run targeted map-clear, reused-slot stale-value, premature physical release and recovery-leak checker negatives. Their simulator-stop policy is distinct from UVM's fatal-report/`$finish` policy, and rejects unrelated failures. These demonstrate that named checkers detect named corruptions; they do not establish mutation completeness or formal proof.

See the [CPU8 mapping](../cores/cpu08/verification/tests.md), [CPU9 mapping](../cores/cpu09/verification/tests.md), [CPU10 mapping](../cores/cpu10/verification/tests.md), and [comparative lesson](scheduling-stages.md). Broader industrial verification techniques—external ISA certification, arbitrary-program generators, reduced formal proofs and physical implementation signoff—remain distinct work with distinct evidence requirements.
