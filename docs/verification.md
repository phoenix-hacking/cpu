# Verification methodology for every CPU

Verification grows with the architecture. UVM supplies reusable components and test control; it does not supply a CPU correctness oracle or make a design verified by itself. The course combines architectural comparison, passive protocol checking, constrained random stimulus, SystemVerilog assertions, functional coverage, targeted mutations, and explicit completion accounting.

**Implemented RTL, standalone and UVM execution:** CPU1 and CPU2, with recorded passing campaigns. **Specified future suites:** CPUs3–28. Consult the separate [CPU1](validation.md) and [CPU2](cpu02-validation.md) validation records for measured evidence. Each `cores/cpuNN/verification.md` contains stable scenario identifiers and the stimulus, expected behavior, observations and coverage needed for that stage. The [suite index](../verification/suite-index.json) distinguishes executable scenario evidence from graduation closure.

## Independent checks at independent boundaries

```mermaid
flowchart TD
    S["UVM sequences"] --> D["Memory or fabric driver"]
    D <--> C["CPU RTL"]
    D --> B["Passive bus monitor"]
    C --> R["Retirement monitor"]
    B --> Q["Scoreboards and assertions"]
    R --> Q
    M["Independent SV reference"] --> Q
    B --> F["Functional coverage"]
    R --> F
```

The memory responder and reference model have separate byte memories. The reference model decodes instructions independently of the RTL decoder. A shared trace type is an interface definition; sharing the DUT's execution function would undermine independence. Passive monitors observe transfers, not the driver's intentions.

At CPU1, check complete retirement records and observed memory transactions. CPU2 adds checks at accepted data requests, accepted fetch ownership and pipeline admission/kill boundaries, because several instructions can overlap. At later stages add independent cache, translation, coherence, vector and DRAM observers. A correct retirement result does not excuse a speculative MMIO write, duplicate fabric completion or illegal DRAM command.

## Suite layers

| Layer | Required evidence | When introduced |
|---|---|---|
| Architectural semantics | Legal/illegal encodings, operand corners, PC/control, registers, memory bytes, traps | CPU1, extended whenever ISA changes |
| Protocol and accounting | Valid/ready stability, no lost/duplicate requests, bounded resources, reset cancellation | CPU1 onward |
| Timing interactions | Backpressure, delayed completion, same-cycle events, reset/fault overlap | CPU1 onward |
| Pipeline and recovery | Forwarding priority, stalls, redirects, oldest fault, squash immunity | CPU2 onward |
| Privilege and translation | Permission, fault attribution, interrupts, invalidation, stale replies | CPU4/5 onward |
| Shared memory | Ownership, atomics, legal weak-memory outcomes, progress assumptions | CPU6 onward |
| Speculation and lifetime | Rename/free-list conservation, ROB order, LSQ validation, late results | CPU8–15 onward |
| Vector and SMT | Mask/tail/restart, per-hart identity, resource contention and fairness | CPU16/17 onward |
| Distributed fabric | Transient states, credit conservation, deadlock scenarios, retries, domains | CPU18 onward |
| Memory/platform/security | Timing, refresh, isolation, virtualization, error containment, recovery | CPU20 onward |
| Research evaluation | Ablations, stable workloads, sensitivity, overhead and negative results | All stages, mandatory CPU27/28 |

The layers are cumulative. Reusing a test means adapting its observation interface and checking its assumptions, not merely copying its class name into a new directory.

## CPU1 executable tests

The fast bench provides a compact mandatory correctness gate: all 40 RV32I operation categories, directed operand and encoding corners, seeded programs, delayed memory, faults, and reset. UVM provides a reusable environment with an active memory agent, a passive bus monitor, a retirement monitor, an independent scoreboard, covergroups, factory overrides, phase objections, and watchdogs.

| UVM test | Purpose |
|---|---|
| `cpu01_smoke_test` | Short architectural and handshake integration |
| `cpu01_random_test` | Random operands and independently randomized request/response delays |
| `cpu01_fault_test` | Illegal encoding, misalignment, fetch/data errors, ECALL |
| `cpu01_reset_test` | Cancel an outstanding transaction, reset the reference epoch, restart |
| `cpu01_latency_test` | Extended memory waits and stable blocked payloads |
| `cpu01_mutation_test` | Corrupt an observed register write; require the differential checker to reject it |

The last test is expected to fail with the specific `CPU01_DIFF` signature. The runner requires that fatal, exactly one reported UVM fatal, zero UVM errors, and no completed-program summary. It rejects an unrelated crash, timeout, or a run without the intended fatal. UVM's default fatal action calls `$finish`, so Verilator can return process status zero even for this expected failure; the UVM report is checked explicitly. Mutation coverage is always excluded from the successful regression's merged database.

The current random instruction skeleton is deliberately structured, with random operands and delays. It is not an unconstrained, arbitrary-length random program generator. The fast suite supplies instruction corners that the UVM skeleton does not exhaustively enumerate.

## CPU2 executable environment

The standalone suite carries the RV32I semantic checks into the pipeline and exercises the twelve [CPU2 scenario IDs](../cores/cpu02/verification.md). Reaching those scenarios is evidence for their checked observations; it does not close every planned cross or prove every invariant formally. The UVM environment adds dedicated hazard, redirect, fault and reset interactions to the reusable architectural checks.

| UVM test | Purpose |
|---|---|
| `cpu02_smoke_test` | Architectural integration across the overlapping pipeline |
| `cpu02_random_test` | Structured legal programs with randomized operands and independent memory timing |
| `cpu02_hazard_test` | Producer priority, load dependency, store operands and simultaneous pipeline movement |
| `cpu02_redirect_test` | Taken control flow, held/outstanding wrong-path fetches and discarded responses |
| `cpu02_fault_test` | Illegal/alignment/access faults with precise architectural termination |
| `cpu02_reset_test` | Joint reset during pending fetch, pending data, held instruction request and occupied-stage conditions |
| `cpu02_latency_test` | Long request/response waits and stable held work |
| `cpu02_mutation_test` | Corrupt observed retirement; require `CPU02_DIFF` |
| `cpu02_fetch_identity_mutation_test` | Corrupt the observed owner of an identical-word fetch; require `CPU02_FETCH_OWNER` |

The independent architectural interpreter precomputes expected retirement and data-access queues for each bounded case. A data-port analysis monitor publishes **accepted requests**, and the scoreboard authorizes each against the next expected access before its side effect can be hidden by later execution. It compares address, direction, byte masks and store data; responses must discharge the matching pending obligation with the expected value or error. The oracle does not consult the DUT's store-authorization decision.

The instruction monitor independently assigns an ID and PC to each accepted fetch. Responses must complete the same owner exactly once. A separate immutable instruction image checks returned words and configured fetch faults; a fault's admitted instruction word is zero under the local contract. Every IF-to-ID admission must match its accepted, completed, undiscarded fetch's ID, PC and word. This matters even when two PCs contain identical instructions. Pipeline observations then maintain an admitted/killed ID ledger: retirement must have a live admitted ID, the expected PC and increasing order. Redirects, discarded fetches and terminal faults invalidate the appropriate younger IDs.

The two passive one-credit bus monitors process an old response before a new request on the same rising edge, conserving accepted/responded/canceled work independently for instruction and data ports. At completion, every driver-memory byte is compared with the reference's independently computed final state. These boundaries catch errors that retirement-value comparison alone can miss.

`make uvm-regress CPU=2` selects seven positive tests at seeds1 and42 and both checker negatives. The expected-failure policy requires exactly one intended fatal, zero errors and no completed-program summary; negative-test coverage is excluded. The separate `make rtl-mutation CPU=2` target builds isolated forwarding-priority and kill-versus-stall defects against the unchanged reference. Its captured campaign detected both. These DUT mutants and monitor-corruption tests exercise different boundaries; they do not establish universal defect detection. See [CPU2's validation record](cpu02-validation.md) for source-bound results.

The recorded CPU2 campaign passed all fourteen positive UVM runs with zero errors and fatals, completing **188 programs and 8,304 compared retirements**. Both checker negatives produced their intended rejection. These results are checked executions under the recorded configuration, not proof over every legal instruction stream or timing schedule.

CPU2's UVM random test is structured random stimulus, not the paired-image metamorphic experiment specified by CPU02-V011. The standalone suite supplies that experiment. Likewise, the four UVM reset trigger classes complement the standalone suite's ten reset-phase scenarios; they are not proof of every simultaneous reset/response/redirect combination.

## Assertions and sampling discipline

CPU1 changes driver inputs on falling edges, samples passive bus transfers on rising edges and samples retirement after the core's nonblocking updates. CPU2 preserves those observation boundaries while accounting for response-dependent request logic: the driver updates response inputs on the falling edge, waits `#1` for combinational settling, then selects request-ready within the low phase. Its passive monitors sample bus and pipeline events at the rising edge. The retirement monitor saves the pre-edge WB sequence ID and, after the NBA updates plus `#1ns`, pairs it with the registered retirement event. Otherwise a newly installed WB instruction could be mistaken for the instruction that just retired. When introducing clocking blocks, preserve equivalent semantics and retest simultaneous events.

CPU1 assertions check stable blocked requests/responses, word-aligned bus addresses, instruction-fetch read semantics, read strobes, `x0` write suppression, trap side effects, and halted-request behavior. Procedural checks complement assertions with outstanding-transaction conservation and completion requirements.

CPU2 applies those protocol properties to both ports and adds held-stage identity checks for ID, EX and MEM, plus frontend invalidation after a redirect. A held stage retains the same valid instruction, PC and sequence ID. EX operands may refresh from a retiring older WB producer; that refresh must not be mistaken for an illegal identity change. Directed kill-versus-stall tests exercise the priority that a hold cannot keep a canceled instruction alive.

For every future assertion, record its reset disable condition, fairness assumptions, and whether the antecedent was exercised. An assertion that never became eligible is not evidence that recovery works. Verilator assertion simulation is not a formal proof; formal runs need a supported formal engine, bounded assumptions, and separate results.

## Coverage that answers a question

Use functional bins for semantic distinctions and crosses for interactions that can break a mechanism. Examples include access size × byte lane × forwarding source, trap class × retirement position × simultaneous redirect, and coherence state × incoming message × output backpressure.

Do not cross every field mechanically. An enormous cross can be expensive and mostly unreachable. Identify legal bins, document exclusions, and keep architectural coverage separate from microarchitectural stress coverage. For CPU1 and CPU2, instruction-operation coverage from the standalone model is a hard gate. UVM covergroups and Verilator code/toggle coverage remain diagnostic evidence, not a declaration of total coverage closure.

CPU2 distinguishes a forwarding mux selection from a consumed result. `mem_consumed` and `wb_consumed` count forwarding when `ex_fire` is true; `held_wb_capture` separately counts WB selection while EX is held. Targeted hazard tests require actual consumed MEM and WB forwarding, not only selected mux values during stalls. These counters support a specific mechanism claim while leaving unimplemented planned crosses open.

CPU2's positive UVM campaign hit **69/70 defined covergroup bins**. The sole unhit defined bin is `retire_cg.operation.auipc`; the standalone corpus exercises AUIPC among its 40 operation categories. The UVM gap remains open. These seventy bins are narrower than the stage's full interaction-cross specification, so even filling that bin would not by itself establish graduation closure.

`make coverage CPU=1` and `make coverage CPU=2` merge each core's successful databases and produce annotated source. CPU1 uses `build/coverage-annotated/`; CPU2 uses `build/cpu02/coverage-annotated/`. Review DUT coverage independently of the UVM library and testbench. A merged percentage that includes library code has no useful interpretation as CPU coverage. Coverage gaps must lead to an added scenario, a justified exclusion or an explicitly open requirement.

## Non-vacuous completion

A passing test must demonstrate that it checked the intended work. CPU1 requires a terminal architectural event, a minimum retirement count, no queued unchecked data, zero outstanding transactions at completed-case boundaries, and conserved accepted/responded/canceled transaction counts. The runner also requires a positive completed-case summary and zero unexpected UVM errors/fatals.

CPU2 additionally requires both precomputed expectation queues to drain, no pending accepted data obligation, no unanswered fetch owner, live ordered retirement identities and final byte-memory agreement. Each bus monitor closes its own accounting. A reset begins a new checked epoch only after applying the joint core/fabric cancellation contract; it cannot silently excuse an independently surviving response.

At later stages, completion includes drained committed stores or explicitly captured external effects, no unfinished scoreboard obligations, and a clearly defined end-of-test quiescence rule. Reset can cancel work only in a reset domain that actually owns it; resetting the scoreboard to hide an outstanding response is a checker bug.

## Scalable verification requirements

**OoO:** key observations by hart, architectural order, and generation; exercise tag reuse and late writebacks; compare committed state independently; check ROB/rename/LSQ ownership locally. Combine misprediction, older exception, replay, and simultaneous resource release rather than testing each only in isolation.

**Vector:** compare element results, masks, tail policy, `vl`, `vtype`, `vstart`, and exceptions at a documented architectural boundary. Test partially completed vector memory instructions and page boundaries. Do not infer vector correctness from a scalar checksum alone.

**SMT and coherence:** use per-hart architectural models plus a separate shared-memory observer. A single sequential interpreter is too strong an oracle for all legal RVWMO executions. Start with precisely defined litmus outcomes from the [RISC-V memory model](https://docs.riscv.org/reference/isa/unpriv/rvwmo.html), then implement independent event-graph/order checks. The absence of a forbidden outcome in random simulation is not proof that it is impossible.

**CSR/platform:** introduce a UVM register model with explicit access policy, reset values, side effects, and predictor rules. Read-clear, write-one-to-clear, privilege, interrupt, and concurrent hardware-update cases need dedicated sequences. CPU1 and CPU2 have no CSR model because they have no CSR interface.

**DRAM:** separate the performance policy from a checker that observes commands and verifies timing, bank state, refresh obligations, and request completion. Never reuse the scheduler's legality function as the sole timing oracle.

**Security/RAS:** define the attacker/error and observation model. Architectural permission tests, fault injection, and trace comparisons cannot establish universal side-channel freedom. Specify the particular isolation or containment property and report its evidence separately.

## Reproducibility and closure

Every result should include the git revision, tool versions, test, seed, configuration, command, counts, pass/fail reason, coverage artifacts, and any waivers. Preserve a failing seed before changing the stimulus. Minimize the program or schedule until the bug is explainable. A new bug gets a directed regression and an invariant when possible.

Use `make regress CPU=1` or `make regress CPU=2` for one core, `make regress-all` for the serial two-core campaign, and `make report CPU=2` for its checked summary at `build/cpu02/results/summary.json`. Build/run provenance binds source inputs, binary, runner scripts, log and coverage hashes. Reporting and merging reject stale or mixed records; the report also rejects missing prerequisites, invalid mutation signatures and stale CPU2 RTL-mutation source hashes. Commands and directories are in [the UVM guide](uvm.md).

A stage's verification suite is complete only after its specified scenarios have executable implementations, checked observations, meaningful coverage, and recorded passing evidence on that stage's RTL. The repository's future suite specifications provide that work breakdown; they do not claim it has already happened.

## Tool capability boundary

This project pins Verilator5.054 and Accellera UVM2020.3.2. [Verilator's change history](https://verilator.org/guide/latest/changes.html) documents rapidly evolving UVM, constrained-random, assertion, and covergroup support; [its UVM tracker](https://github.com/verilator/verilator/issues/1538) remains relevant. Run a small capability test before depending on a new language feature, and pin any change that alters seed or sampling behavior.

Verilator is predominantly a two-state simulator. It does not replace four-state X-propagation studies, CDC/RDC analysis, analog/PHY verification, gate-level timing, or physical signoff. Those are additional, explicitly tracked gates when a stage makes the corresponding claims. The CPU1 and CPU2 suites make none of those claims.
