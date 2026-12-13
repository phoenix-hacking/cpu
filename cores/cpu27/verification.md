# CPU27 verification plan

**Executed for the finite stage contract.** The [validation report](validation.md) defines configurations, measured groups and limits. The [scenario ledger](verification/requirements.json) links executable checks to [source-bound results](verification/results.json). The CPU25 die transport is intentionally absent from this monolithic configuration. Its historical results remain in the inherited evidence chain.

## Environment and observation

Extend the OoO UVM environment with active/backing window observation, promotion and register-lifetime monitors, hierarchical readiness events, and controllable long-latency execution. Preserve SMT/vector/VM/coherence environments rather than replacing them with scheduler-only tests.

A dependency-graph oracle tracks each instruction, producer generation and operand readiness independent of queue placement. A reference ledger models architectural/checkpoint/consumer/replay ownership of physical values and validates reclamation against that set.

Use [UVM](../../docs/uvm.md) virtual sequences to coordinate independent agents. Passive monitors publish accepted requests, responses, cancellations, architectural events, and errors through analysis ports. Scoreboards identify operations by the full domain/hart/epoch/transaction tuple applicable to this stage, not response arrival order. Reset changes the epoch and resolves outstanding work under the specified reset contract. Protocol monitors check stability under backpressure and exactly one terminal outcome per accepted transaction.

## Stage scenarios

| ID | Requirement and stimulus | Independent checker / assertion or formal obligation | Functional coverage and closure evidence |
|---|---|---|---|
| CPU27-V001 | Complete a producer before, during and after its consumer moves from backing to active storage. | No-lost-wakeup property requires the live consumer to observe true readiness; same-cycle promotion/completion is merged correctly. | Completion/promotion ordering × operand index × producer latency × queue slot. |
| CPU27-V002 | Coincide promotion, completion, branch squash, replay and interrupt selection. | Age/epoch oracle resolves priority and prevents a squashed entry or stale result from reappearing. | Every event pair and reachable triple × older/younger relation × active/backing location. |
| CPU27-V003 | Retire up to eight instructions with an exception or unvalidated operation at each prefix position. | Commit oracle accepts only a contiguous eligible age prefix; precise trap state matches the sequential model. | Commit count 0–8 × blocking position × SMT hart × wrap boundary. |
| CPU27-V004 | Fill the backing window with long chains and continual ready younger work. | Bounded promotion/service checker prevents starvation under declared readiness and resource assumptions. | Age bucket × ready/not ready × active-space pressure × promotion policy. |
| CPU27-V005 | Release physical registers while checkpoints, unissued consumers or replay references remain. | Independent ownership ledger forbids freeing any live reference; reference-count conservation includes simultaneous events. | Reference type × count boundary × overwrite × last-consumer/recovery coincidence. |
| CPU27-V006 | Recover branches and memory-order violations spanning both scheduler levels and vector work. | Architectural/recovery model restores maps and removes precisely younger work without losing surviving dependencies. | Recovery source × checkpoint depth × queue location × partial vector progress. |
| CPU27-V007 | Wrap ROB, dependency-index, physical-tag and generation fields at maximum configured capacity. | Identity oracle forbids live alias and stale completion acceptance; circular-age comparisons remain consistent. | Each wrap boundary × outstanding old event × capacity 384/512 or declared reduced variants. |
| CPU27-V008 | Stress operand banks, wakeup fanout and bypass collisions across all issue ports. | Operand provenance checker verifies correct value/producer and legal resource arbitration; no silent missed writeback. | Bank/port conflict × source count × fanout boundary × mixed operation latency. |
| CPU27-V009 | Run two-hart competing workloads with quotas and checkpoint pressure. | Per-hart identity and resource-conservation models preserve isolation and documented fairness across both windows. | Hart pair × quota edge × long miss × branch/vector mix. |
| CPU27-V010 | Reset or disable research mechanisms with entries in every structure. | Reset/configuration contract cancels or drains accepted work and prevents stale promotion or register release afterward. | Structure occupancy × reset phase × late completion × mechanism-enable transition. |
| CPU27-V011 | Compare independent capacity and mechanism ablations under fixed workloads and constraints. | Retirement outputs match; independent metrics reconcile instruction counts, promotion and occupancy; timing/area evidence is separate. | ROB/IQ/PRF sweep × each mechanism off/on × compute/branch/memory/vector/SMT workload. |
| CPU27-V012 | Mutate promotion wakeup merge, checkpoint reference tracking, age comparison and generation match. | Readiness, lifetime, precise-commit and identity checkers each detect the assigned mutation. | Every mutant detected at reduced wrap-friendly and large target configurations. |

## Closure and evidence

Close producer/promotion/recovery races, all register-reference classes, circular-age boundaries and SMT/vector interactions. Require timing/area reports before any equal-budget performance claim. Research capacities and SOTA comparisons remain hypotheses until executable DUT and measured evidence exist.

Every row needs a linked executable sequence/property, deterministic replay seed, observed checker result, and achieved functional bins before promotion. Crosses must include reachable corner combinations rather than only individual coverpoints. Unreachable bins need a reviewed configuration or formal justification. Code coverage supplements these requirements and cannot replace them. Inject the listed checker mutations and demonstrate that the expected monitor or scoreboard fails; an always-green test is insufficient.

Run the supported SystemVerilog/UVM subset on the pinned Verilator toolchain in [the common verification guide](../../docs/verification.md). Formal obligations and CDC/RDC analysis require separate evidence when Verilator cannot establish them; label such results pending. Finish with the [assessment gates](../../docs/assessment.md), cumulative Linux/VM workloads appropriate to this stage, and [source/version records](../../docs/sources.md).
