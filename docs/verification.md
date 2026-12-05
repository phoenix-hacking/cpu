# Verification methodology for every CPU

Verification grows with the architecture. UVM supplies reusable components and test control; it does not supply a CPU correctness oracle or make a design verified by itself. The course combines architectural comparison, passive protocol checking, constrained random stimulus, SystemVerilog assertions, functional coverage, targeted mutations, and explicit completion accounting.

**Implemented execution:** CPU1. **Specified future suites:** CPUs2–28. Each `cores/cpuNN/verification.md` contains stable scenario identifiers and the stimulus, expected behavior, observations, and coverage needed for that stage. The [suite index](../verification/suite-index.json) records this distinction in machine-readable form.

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

At CPU1, check complete retirement records and observed memory transactions. At later stages add independent cache, translation, coherence, vector, and DRAM observers. A correct retirement result does not excuse a speculative MMIO write, duplicate fabric completion, or illegal DRAM command.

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

## Assertions and sampling discipline

The driver changes inputs on falling edges. The passive bus monitor samples the transfer at rising edges. The retirement monitor samples after the core's nonblocking updates. This fixed-clock arrangement avoids using a request accepted at one edge as if it were a different transaction after state updates. When a future interface uses clocking blocks, preserve equivalent sampling semantics and retest simultaneous events.

CPU1 assertions check stable blocked requests/responses, word-aligned bus addresses, instruction-fetch read semantics, read strobes, `x0` write suppression, trap side effects, and halted-request behavior. Procedural checks complement assertions with outstanding-transaction conservation and completion requirements.

For every future assertion, record its reset disable condition, fairness assumptions, and whether the antecedent was exercised. An assertion that never became eligible is not evidence that recovery works. Verilator assertion simulation is not a formal proof; formal runs need a supported formal engine, bounded assumptions, and separate results.

## Coverage that answers a question

Use functional bins for semantic distinctions and crosses for interactions that can break a mechanism. Examples include access size × byte lane × forwarding source, trap class × retirement position × simultaneous redirect, and coherence state × incoming message × output backpressure.

Do not cross every field mechanically. An enormous cross can be expensive and mostly unreachable. Identify legal bins, document exclusions, and keep architectural coverage separate from microarchitectural stress coverage. For CPU1, instruction operation coverage from the standalone model is a hard gate; UVM covergroups and Verilator code/toggle coverage are diagnostic evidence, not a declaration of total coverage closure.

`make coverage` merges successful run databases and produces annotated source. Review DUT coverage independently of the UVM library and testbench. A merged percentage that includes library code has no useful interpretation as CPU coverage. Coverage gaps must lead to an added scenario, a justified exclusion, or an explicitly open requirement.

## Non-vacuous completion

A passing test must demonstrate that it checked the intended work. CPU1 requires a terminal architectural event, a minimum retirement count, no queued unchecked data, zero outstanding transactions at completed-case boundaries, and conserved accepted/responded/canceled transaction counts. The runner also requires a positive completed-case summary and zero unexpected UVM errors/fatals.

At later stages, completion includes drained committed stores or explicitly captured external effects, no unfinished scoreboard obligations, and a clearly defined end-of-test quiescence rule. Reset can cancel work only in a reset domain that actually owns it; resetting the scoreboard to hide an outstanding response is a checker bug.

## Scalable verification requirements

**OoO:** key observations by hart, architectural order, and generation; exercise tag reuse and late writebacks; compare committed state independently; check ROB/rename/LSQ ownership locally. Combine misprediction, older exception, replay, and simultaneous resource release rather than testing each only in isolation.

**Vector:** compare element results, masks, tail policy, `vl`, `vtype`, `vstart`, and exceptions at a documented architectural boundary. Test partially completed vector memory instructions and page boundaries. Do not infer vector correctness from a scalar checksum alone.

**SMT and coherence:** use per-hart architectural models plus a separate shared-memory observer. A single sequential interpreter is too strong an oracle for all legal RVWMO executions. Start with precisely defined litmus outcomes from the [RISC-V memory model](https://docs.riscv.org/reference/isa/unpriv/rvwmo.html), then implement independent event-graph/order checks. The absence of a forbidden outcome in random simulation is not proof that it is impossible.

**CSR/platform:** introduce a UVM register model with explicit access policy, reset values, side effects, and predictor rules. Read-clear, write-one-to-clear, privilege, interrupt, and concurrent hardware-update cases need dedicated sequences. CPU1 has no CSR model because it has no CSR interface.

**DRAM:** separate the performance policy from a checker that observes commands and verifies timing, bank state, refresh obligations, and request completion. Never reuse the scheduler's legality function as the sole timing oracle.

**Security/RAS:** define the attacker/error and observation model. Architectural permission tests, fault injection, and trace comparisons cannot establish universal side-channel freedom. Specify the particular isolation or containment property and report its evidence separately.

## Reproducibility and closure

Every result should include the git revision, tool versions, test, seed, configuration, command, counts, pass/fail reason, coverage artifacts, and any waivers. Preserve a failing seed before changing the stimulus. Minimize the program or schedule until the bug is explainable. A new bug gets a directed regression and an invariant when possible.

A stage's verification suite is complete only after its specified scenarios have executable implementations, checked observations, meaningful coverage, and recorded passing evidence on that stage's RTL. The repository's future suite specifications provide that work breakdown; they do not claim it has already happened.

## Tool capability boundary

This project pins Verilator5.054 and Accellera UVM2020.3.2. [Verilator's change history](https://verilator.org/guide/latest/changes.html) documents rapidly evolving UVM, constrained-random, assertion, and covergroup support; [its UVM tracker](https://github.com/verilator/verilator/issues/1538) remains relevant. Run a small capability test before depending on a new language feature, and pin any change that alters seed or sampling behavior.

Verilator is predominantly a two-state simulator. It does not replace four-state X-propagation studies, CDC/RDC analysis, analog/PHY verification, gate-level timing, or physical signoff. Those are additional, explicitly tracked gates when a stage makes the corresponding claims. The implemented CPU1 suite makes none of those claims.
