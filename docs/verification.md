# Verification methodology for every CPU

Verification grows with the architecture. UVM supplies reusable components and test control; it does not supply a CPU correctness oracle or make a design verified by itself. The course combines architectural comparison, passive protocol checking, constrained random stimulus, SystemVerilog assertions, functional coverage, targeted mutations, and explicit completion accounting.

**Implemented RTL, standalone tests, and UVM environments:** CPU1–CPU14. See the [current independent build guide](standalone.md) for the distinction between backend and full-core coverage. CPU3 also has arithmetic/compressed/cache units; CPU4 adds CSR/PMP/peripheral units and complete-SoC firmware execution. CPU5 adds independent RV64/FP/translation checks and supervisor firmware; CPU6 adds coherent two-hart execution and protocol ownership; CPU7 adds pairing, predictor history and lane ordering. CPU8–CPU10 add dynamic scheduling, producer-version and physical-lifetime ledgers with actual ISA/SMP regression. CPU11 adds memory speculation and CPU12 adds a four-wide decoupled frontend; both have [fresh source-bound finite graduation evidence](cpu11-cpu12-qualification.md), with their source-loss and reconstruction history preserved in the [publication record](cpu11-cpu12-publication.md). CPU13 adds LUI/ADDI fusion and decoded-operation reuse; its [validation record](../cores/cpu13/validation.md) identifies the current qualification status. CPU15 is in development. The remaining lessons have individual suite specifications. Consult the separate [CPU1](../cores/cpu01/validation.md), [CPU2](../cores/cpu02/validation.md), [CPU3](../cores/cpu03/validation.md), and [CPU4](../cores/cpu04/validation.md) records for measured evidence and remaining obligations. Each `cores/cpuNN/verification.md` contains stable scenario identifiers and the stimulus, expected behavior, observations and coverage needed for that stage. Its `verification/tests.md` maps implemented checks to those requirements. The [suite index](../verification/suite-index.json) distinguishes executable evidence from graduation closure.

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

At CPU1, check complete retirement records and observed memory transactions. CPU2 adds accepted data requests, accepted fetch ownership and pipeline admission/kill boundaries because several instructions overlap. CPU3 adds cache ownership, byte-addressed instruction assembly, and physical memory that can lag architectural stores. CPU4 adds complete architectural CSR state, protection before side effects, precise asynchronous events, and independent device/DMA observers. Later stages add translation, coherence, vector and DRAM checks. A correct retirement result does not excuse a speculative MMIO write, duplicate fabric completion or illegal DRAM command.

## Suite layers

| Layer | Required evidence | When introduced |
|---|---|---|
| Architectural semantics | Legal/illegal encodings, operand corners, PC/control, registers, memory bytes, traps | CPU1, extended whenever ISA changes |
| Protocol and accounting | Valid/ready stability, no lost/duplicate requests, bounded resources, reset cancellation | CPU1 onward |
| Timing interactions | Backpressure, delayed completion, same-cycle events, reset/fault overlap | CPU1 onward |
| Pipeline and recovery | Forwarding priority, stalls, redirects, oldest fault, squash immunity | CPU2 onward |
| Cached instruction/data supply | Dirty ownership, refill completion, errors, compressed boundaries, FENCE.I publication | CPU3 onward |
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

`make uvm-regress CPU=2` selects seven positive tests at seeds1 and42 and both checker negatives. The expected-failure policy requires exactly one intended fatal, zero errors and no completed-program summary; negative-test coverage is excluded. The separate `make rtl-mutation CPU=2` target builds isolated forwarding-priority and kill-versus-stall defects against the unchanged reference. Its captured campaign detected both. These DUT mutants and monitor-corruption tests exercise different boundaries; they do not establish universal defect detection. See [CPU2's validation record](../cores/cpu02/validation.md) for source-bound results.

The recorded CPU2 campaign passed all fourteen positive UVM runs with zero errors and fatals, completing **188 programs and 8,304 compared retirements**. Both checker negatives produced their intended rejection. These results are checked executions under the recorded configuration, not proof over every legal instruction stream or timing schedule.

CPU2's UVM random test is structured random stimulus, not the paired-image metamorphic experiment specified by CPU02-V011. The standalone suite supplies that experiment. Likewise, the four UVM reset trigger classes complement the standalone suite's ten reset-phase scenarios; they are not proof of every simultaneous reset/response/redirect combination.

## CPU3: preserve meaning while ownership moves

CPU3's whole-core suite extends the independent architectural oracle to RV32IMC and Zifencei. Original compressed encodings and instruction lengths survive retirement, and fetch errors preserve the original PC even when the failed half lies in a different cache line. M arithmetic is checked against separately authored full-width SystemVerilog arithmetic, with explicit zero-divisor and signed-overflow cases. The model does not call the DUT decompressor or iterative arithmetic unit.

The external memory agent, architectural reference, and UVM physical-memory prediction have separate storage. A retired store can update architectural bytes while the external copy remains old. Accepted cache writebacks require a retired dirty owner and independently correct data before the endpoint can apply their effects. Successful word responses populate a four-beat ledger; only complete writebacks discharge dirty ownership. A final FENCE.I makes the normal test epilogue's full byte-memory comparison meaningful.

Refill installation has a different obligation: a live miss owner, four successful aligned read responses, and the current independently tracked invalidation generation. An error or invalidation cannot silently turn partial old data into a complete new line. The controlled stale-generation checker negative waits for a real invalidation, then misreports an old generation at an install and requires `CPU03_REFILL_OWNER`. This demonstrates sensitivity of that boundary without claiming that the unmodified cache generated the defect.

The 78-program standalone suite gates all 40 base operations, eight M operations, 26 integer compressed families, 13 adapted illegal-encoding cases, and CPU03-V001–V012. Its separate units exhaust the 49,152 compressed-quadrant halfwords and exercise arithmetic abort/reset plus cache error/reset states. Exhaustive compressed decoding is not exhaustive instruction-stream or cache verification. The UVM environment supplies reusable constrained stimulus, passive monitors, covergroups, and nine positive test classes; its compressed program subset is smaller than the standalone/unit enumeration. [CPU3's test map](../cores/cpu03/verification/tests.md) explains the distinction.

Uncached transactions do not allocate lines. The standalone bench authorizes device requests against an independent execution plan; UVM additionally checks accepted/completed ownership, retired-store effect counts, and final bytes. These checks are needed because duplicate writes can be invisible in a final-memory comparison. The self-modifying-code program executes an old function, changes its bytes through D-cache, runs FENCE.I, and requires the new instruction to execute.

## CPU4: independently check the protected architectural boundary

CPU4's reference extends CPU3 with CSR instruction semantics, WARL policy, machine/user state, PMP, trap entry, MRET, and interrupt eligibility/priority. Physical clock ticks and externally driven time/IRQ inputs enter that model independently of retirement. The testbench compares the entire CSR snapshot every active clock, including counter changes during stalls and debug halt. It never uses a DUT CSR readback as the expected answer.

The 42 protected-core programs exercise actual CSR instructions through the cached pipeline. They check six CSR forms, suppression and read-only legality, counter writes/rollover/inhibition, older-store preservation and younger-store killing around faults, nested software-managed trap state, MRET to user mode, three active PMP range forms, locked/overlapping regions, denied device traffic, DIV/IRQ overlap, enable re-evaluation, synchronous-fault priority, WFI wake, boundary debug, and cold reset. Their non-vacuity gate covers CPU04-V001–V006, V011, and V012. [The scenario map](../cores/cpu04/verification/tests.md) assigns peripheral scenarios V007–V010 to the executables that actually instantiate those devices.

PMP permission is checked before each architectural demand. Whole-line permission additionally decides whether allocation is allowed; a legal small-region access can bypass the cache. The checker must not label that bypass store as a dirty cached line. CPU4 deliberately serializes CSR, MRET, and WFI operations with cache maintenance, so tests of a policy update must describe that real behavior rather than claim a line remained valid across an invalidating transition.

The unit suite drives CSR/PMP and actual peripheral/fabric ports, including FIFO backpressure, timer rollover, DMA descriptor validation, a separate DMA firewall, write errors, reset ownership, and round-robin arbitration. The SoC suite runs the declared bare-metal firmware image through the connected CPU, peripherals, and DMA. It independently verifies architectural events, every-cycle CSR state, expected device reads/effects, DMA payloads, console bytes, actual WFI sleep, and debug stepping. A polling loop can retire a different number of instructions under different delays; fixed architectural/device outcomes remain the comparison target.

The SoC's uncached shared-buffer policy avoids a cache-coherence requirement for this milestone. It does not establish a cached-buffer DMA maintenance experiment, RTOS boot, a standard debug transport, physical UART serialization, or immutable ROM boot. These limits remain graduation work, rather than being counted as passed because the protected firmware completed.

## Assertions and sampling discipline

CPU1 changes driver inputs on falling edges, samples passive bus transfers on rising edges and samples retirement after the core's nonblocking updates. CPU2 preserves those observation boundaries while accounting for response-dependent request logic: the driver updates response inputs on the falling edge, waits `#1` for combinational settling, then selects request-ready within the low phase. Its passive monitors sample bus and pipeline events at the rising edge. The retirement monitor saves the pre-edge WB sequence ID and, after the NBA updates plus `#1ns`, pairs it with the registered retirement event. Otherwise a newly installed WB instruction could be mistaken for the instruction that just retired. When introducing clocking blocks, preserve equivalent semantics and retest simultaneous events.

CPU1 assertions check stable blocked requests/responses, word-aligned bus addresses, instruction-fetch read semantics, read strobes, `x0` write suppression, trap side effects, and halted-request behavior. Procedural checks complement assertions with outstanding-transaction conservation and completion requirements.

CPU2 applies those protocol properties to both ports and adds held-stage identity checks for ID, EX and MEM, plus frontend invalidation after a redirect. A held stage retains the same valid instruction, PC and sequence ID. EX operands may refresh from a retiring older WB producer; that refresh must not be mistaken for an illegal identity change. Directed kill-versus-stall tests exercise the priority that a hold cannot keep a canceled instruction alive.

For every future assertion, record its reset disable condition, fairness assumptions, and whether the antecedent was exercised. An assertion that never became eligible is not evidence that recovery works. Verilator assertion simulation is not a formal proof; formal runs need a supported formal engine, bounded assumptions, and separate results.

## Coverage that answers a question

Use functional bins for semantic distinctions and crosses for interactions that can break a mechanism. Examples include access size × byte lane × forwarding source, trap class × retirement position × simultaneous redirect, and coherence state × incoming message × output backpressure.

Do not cross every field mechanically. An enormous cross can be expensive and mostly unreachable. Identify legal bins, document exclusions, and keep architectural coverage separate from microarchitectural stress coverage. CPU1/CPU2 base-operation coverage, CPU3 base/M/compressed-family coverage, and CPU4 CSR/trap/PMP/debug/reset categories have explicit standalone gates. UVM covergroups and Verilator code/toggle coverage remain diagnostic evidence, not a declaration of total coverage closure. Synthetic fetch/interrupt events with zero instruction bits cannot earn a legal compressed-family hit.

CPU2 distinguishes a forwarding mux selection from a consumed result. `mem_consumed` and `wb_consumed` count forwarding when `ex_fire` is true; `held_wb_capture` separately counts WB selection while EX is held. Targeted hazard tests require actual consumed MEM and WB forwarding, not only selected mux values during stalls. These counters support a specific mechanism claim while leaving unimplemented planned crosses open.

CPU2's positive UVM campaign hit **69/70 defined covergroup bins**. The sole unhit defined bin is `retire_cg.operation.auipc`; the standalone corpus exercises AUIPC among its 40 operation categories. The UVM gap remains open. These seventy bins are narrower than the stage's full interaction-cross specification, so even filling that bin would not by itself establish graduation closure.

The recorded CPU3 campaign hits **62/80 ordinary UVM bins**; CPU4 hits **53/102**, comprising inherited cached-core **37/80** and privileged **16/22**. Their validation pages list the open goals. In particular, the wider standalone/unit instruction coverage does not fill an unhit UVM bin. The report collector uses Verilator's bin-type metadata to exclude `ignore_bins` and `illegal_bins` from the functional-goal denominator. It preserves their names and counts separately and rejects any hit illegal bin. An ignored event is not an uncovered goal, and an illegal event is a failure condition rather than a goal to reach.

`make coverage CPU=N` for N=1–4 merges that core's successful databases and produces annotated source. CPU1 uses `build/coverage-annotated/`; later implemented cores use `build/cpuNN/coverage-annotated/`. CPU4's report distinguishes inherited cached-core covergroups from privileged-state covergroups. Review DUT coverage independently of the UVM library and testbench. A merged percentage that includes library code has no useful interpretation as CPU coverage. Coverage gaps must lead to an added scenario, a justified exclusion or an explicitly open requirement.

## Non-vacuous completion

A passing test must demonstrate that it checked the intended work. CPU1 requires a terminal architectural event, a minimum retirement count, no queued unchecked data, zero outstanding transactions at completed-case boundaries, and conserved accepted/responded/canceled transaction counts. The runner also requires a positive completed-case summary and zero unexpected UVM errors/fatals.

CPU2 additionally requires both precomputed expectation queues to drain, no pending accepted data obligation, no unanswered fetch owner, live ordered retirement identities and final byte-memory agreement. Each bus monitor closes its own accounting. A reset begins a new checked epoch only after applying the joint core/fabric cancellation contract; it cannot silently excuse an independently surviving response.

CPU3 additionally requires complete cache ownership and externally published bytes at its fenced epilogue. CPU4 completes at a declared program PC followed by a drained debug halt, rather than interpreting a resumable exception as program termination. Its SoC requires the expected trap counts, copied bytes, console sequence, actual sleep, and completed debug exercise. At later stages retain this principle: committed stores must drain or have explicitly captured effects, and no scoreboard obligation may remain unexplained. Reset can cancel work only in a reset domain that actually owns it; resetting the scoreboard to hide an outstanding response is a checker bug.

## Scalable verification requirements

**OoO:** key observations by hart, architectural order, and generation; exercise tag reuse and late writebacks; compare committed state independently; check ROB/rename/LSQ ownership locally. Combine misprediction, older exception, replay, and simultaneous resource release rather than testing each only in isolation.

**Vector:** compare element results, masks, tail policy, `vl`, `vtype`, `vstart`, and exceptions at a documented architectural boundary. Test partially completed vector memory instructions and page boundaries. Do not infer vector correctness from a scalar checksum alone.

**SMT and coherence:** use per-hart architectural models plus a separate shared-memory observer. A single sequential interpreter is too strong an oracle for all legal RVWMO executions. Start with precisely defined litmus outcomes from the [RISC-V memory model](https://docs.riscv.org/reference/isa/unpriv/rvwmo.html), then implement independent event-graph/order checks. The absence of a forbidden outcome in random simulation is not proof that it is impossible.

**CSR/platform:** CPU4 has an independent architectural CSR model and peripheral observers. A future generated UVM register-abstraction layer must retain explicit access policy, reset values, side effects, and predictor rules; using UVM does not itself mean RAL is implemented. Read-clear, write-one-to-clear, privilege, interrupt, and concurrent hardware-update cases need dedicated observations. CPU1 and CPU2 have no CSR implementation because their execution environment is terminal.

**DRAM:** separate the performance policy from a checker that observes commands and verifies timing, bank state, refresh obligations, and request completion. Never reuse the scheduler's legality function as the sole timing oracle.

**Security/RAS:** define the attacker/error and observation model. Architectural permission tests, fault injection, and trace comparisons cannot establish universal side-channel freedom. Specify the particular isolation or containment property and report its evidence separately.

## Reproducibility and closure

Every result should include the git revision, tool versions, test, seed, configuration, command, counts, pass/fail reason, coverage artifacts, and any waivers. Preserve a failing seed before changing the stimulus. Minimize the program or schedule until the bug is explainable. A new bug gets a directed regression and an invariant when possible.

Use `make regress CPU=N` for one implemented core or `make regress-all` for the serial CPU1–CPU14 campaign. CPU3 regression includes its unit suite; CPU4 also includes its three-configuration complete-SoC campaign. `make report CPU=N` validates already executed prerequisites and writes `build/cpuNN/results/summary.json` (CPU1 retains `build/results/`). Maintained snapshots belong in each CPU's `verification/evidence/` folder.

Build/run provenance binds source inputs, binary, runner scripts, command, log, and successful coverage hashes. CPU4 SoC provenance also includes its assembly, generated image, image manifest, and construction utility. The canonical SoC runner rejects an arbitrary firmware override whose source was not in the build contract. Reporting and merging reject stale or mixed records, missing prerequisites, incorrect checker-negative signatures, and stale CPU2 RTL-mutation source hashes. Moving a source file changes that identity even when its contents are unchanged, so the per-CPU folder migration requires fresh builds. Commands and directories are in [the UVM guide](uvm.md).

A stage's verification suite is complete only after its specified scenarios have executable implementations, checked observations, meaningful coverage, and recorded passing evidence on that stage's RTL. The repository's future suite specifications provide that work breakdown; they do not claim it has already happened.

## Tool capability boundary

This project pins Verilator5.054 and Accellera UVM2020.3.2. [Verilator's change history](https://verilator.org/guide/latest/changes.html) documents rapidly evolving UVM, constrained-random, assertion, and covergroup support; [its UVM tracker](https://github.com/verilator/verilator/issues/1538) remains relevant. Run a small capability test before depending on a new language feature, and pin any change that alters seed or sampling behavior.

Verilator is predominantly a two-state simulator. It does not replace four-state X-propagation studies, CDC/RDC analysis, analog/PHY verification, gate-level timing, or physical signoff. Those are additional, explicitly tracked gates when a stage makes the corresponding claims. The CPU1–CPU13 suites make none of those claims. The modern techniques exercised here are concrete checks with executable evidence, not a blanket claim of complete UVM support or state-of-the-art verification closure.

## CPU8–CPU10: scheduling and lifetime campaigns

The three stages retain separate backends and CPU folders. CPU8 reserves one outstanding architectural writer until retirement; CPU9 stores tagged speculative versions in its ROB; CPU10 moves values into physical register files and accounts for committed, speculative and still-consumed lifetimes. The [comparative lesson](scheduling-stages.md) explains the resulting behavior and the limits of aggregate cycle comparisons.

Each canonical manifest runs fourteen new scheduling programs, twenty-three inherited RV64 programs and actual coherent two-hart privileged software at four timing/seed configurations. Direct MDU tests compare genuine iterative operations with independent wide SV arithmetic. CPU8's small queue ledger tests scheduling; CPU9 uses four- and eight-entry queues; CPU10 uses both 33- and 36-register integer/FP PRFs to force exhaustion and recovery reuse. Unit synthetic payloads validate control/ownership, while actual instruction semantics are checked by the independent full-core interpreter.

Each stage has sixteen positive UVM classes at two seeds and two architectural/source checker negatives. CPU9 and CPU10 additionally have two targeted standalone checker negatives each. Exact markers, exit behavior, minimum work and source/log fingerprints are checked by `tools/advanced.py` and `tools/evidence.py`; an arbitrary crash cannot satisfy an intended negative test. The [per-stage records](../cores/cpu08/validation.md) preserve source-bound results and open functional bins.

These simulations establish executable learning milestones. They do not claim every scenario cross, arbitrary concurrent branch/memory timing, external ISA certification, Linux userspace graduation, formal proof, warm-reset cache persistence or physical timing closure. Conservative head-only serial service is retained until the later memory-speculation lesson.

## CPU11 and CPU12 finite graduation

The original CPU11/CPU12 canonical campaigns remain required within the expanded 160- and 199-outcome manifests. Complete finite matrix products cover every applicable scenario; every configured positive must observe its own whole group. Exact checker negatives require same-binary positive controls. CPU11 additionally requires eight actual-RTL bounded safety cases and 32 reached covers. CPU12 requires its own inherited architecture/platform campaigns and matched frontend measurements with exact architectural equality.

`make qualification CPU=11 JOBS=1` and `make qualification CPU=12 JOBS=1` execute and bind these obligations. `make graduation CPU=N` then revalidates current raw run products, coverage, finite witnesses, and the stage-specific formal or measurement records. The GitHub CPU11/CPU12 jobs require this fresh graduation check. A passing simulation summary or edited requirement status is insufficient.

The [qualification guide](cpu11-cpu12-qualification.md), [CPU11 record](../cores/cpu11/validation.md) and [CPU12 record](../cores/cpu12/validation.md) state the finite domains, legal preparations and limits. Generic `verification_closure` metadata remains `not_claimed` for universal correctness or physical signoff; separate `graduation_status` metadata records completion of the declared finite curriculum contract.

## CPU13 fusion and decoded-cache qualification

CPU13 preserves all inherited canonical obligations in a 751-outcome manifest: 694 positive executions and 57 exact checker negatives across 35 tiers. Changed full-core and frontend integrations run with both features disabled, fusion alone, decoded cache alone, and both enabled. Its final gate also requires all eleven applicable finite feature products, fourteen actual-RTL bounded safety cases, 84 reachability covers, and 416 full-core measurement rows. The [test map](../cores/cpu13/verification/tests.md) identifies the commands and independent observation boundaries.

The smoke stimulus explicitly includes eligible LUI/ADDI pairs. Each of its two programs must independently observe an accepted pair and both accepted member completions when fusion is enabled; disabled runs must observe no fusion activity. Eight supplementary omission negatives remove the added stimulus from program one or program two and must fail specifically at `CPU13_FUSION_EMPTY`. These are separate from the 751 canonical outcomes and their 57 negatives. They never contribute positive coverage.

`make qualification CPU=13 JOBS=1 CPU13_WORKERS=2` executes or revalidates the campaign, coverage, supplementary controls and formal checks before binding graduation. `make graduation CPU=13` rechecks the stored evidence, including the eight canonical smoke controls and all eight supplementary rejections. Source changes, incomplete per-program observations, an unrelated fatal, or missing raw products block acceptance. The [validation record](../cores/cpu13/validation.md) states which obligations have actually completed.
