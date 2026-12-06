# CPU9 verification plan

**Status:** executable RTL and simulation suites are implemented. The [test mapping](verification/tests.md) and [validation record](validation.md) identify executed evidence; the remaining crosses and formal/graduation obligations below stay open. [Lesson](README.md). Inherit [CPU8](../cpu08/verification.md), replacing the baseline one-writer restriction with tagged producer identities while retaining precise retirement and conservative memory scheduling.

## Environment

Add producer-map, reservation-station, result-bus, and data-in-ROB monitors to the shared [SV/UVM environment](../../docs/uvm.md). An independent SV dependency graph assigns dynamic versions to architectural writes; its identities need not equal DUT tags. Match observed operand producers to that graph and compare retirement to the ISA model. A protocol ledger tracks FU/ROB generations. Follow [verification policy](../../docs/verification.md).

| ID | Stimulus and required behavior | Checker / assertion or formal obligation | Coverage |
|---|---|---|---|
| CPU09-V001 | Execute the lesson's two writers to `x5` with consumers between/after them; complete the younger writer first. | Independent dependency graph checks each consumer receives its own youngest older producer. | RAW/WAW/WAR combination × completion order × source port. |
| CPU09-V002 | Dispatch a consumer on the exact cycle its producer broadcasts, after completion, and at producer retirement. | Source capture/readiness checker prevents lost wakeup and stale ARF fallback. | Dispatch relative to broadcast/retire × value/tag source × ready state. |
| CPU09-V003 | Retire an older writer while the map already points to a younger same-register writer. | Conditional map-clear assertion: clear only if map still names retiring producer. | Map equal/different × same-cycle rename × destination class. |
| CPU09-V004 | Have one broadcast match several station operands and both sources of one consumer; include equal index/different generation tags. | Tag/value association checker wakes all valid matches and no stale or different owner. | Fanout × dual-source match × tag generation × station age. |
| CPU09-V005 | Saturate common result bus with simultaneous ALU, multiply, FP, and load completions. | Arbitration ledger ensures retained losing results, one accepted broadcast per port, and eventual fair service. | Producer set × winner/loser × wait length × squash while waiting. |
| CPU09-V006 | Fill and wrap ROB while allocation, writeback, exception recording, and multi-retire coincide. | Entry/age conservation and no-overwrite proof; retire only completed oldest contiguous prefix. | Occupancy × wrap × completion-hole pattern × concurrent events. |
| CPU09-V007 | Rename dual bundles with source/destination chains and insufficient ROB or reservation capacity. | Transactional dispatch checker accepts a valid prefix and changes maps only for accepted instructions. | Alias pattern × resource shortage × accepted prefix × destination zero. |
| CPU09-V008 | Resolve nested branches out of order; test retirement-delayed recovery, committed-boundary restart, or surviving-map recovery. | Map/PC oracle preserves or re-executes all older effects; jumping to target after discarding older uncommitted work is rejected. | Nested depth × resolving age × surviving writers × recovery mode. |
| CPU09-V009 | Return late FU result after its ROB slot has been squashed and reused. | Generation-qualified result ownership; stale completion cannot change busy/result/exception state. | FU type × reuse wrap × old/new generation × broadcast timing. |
| CPU09-V010 | Record a younger exception while older instructions and stores are unresolved. | Precise-retirement model verifies fault delayed to head, older commits preserved, younger side effects absent. | Fault kind × ROB position × older memory state × FP flags. |
| CPU09-V011 | Loads wait behind unresolved older stores; MMIO waits at the safe boundary despite available reservation stations. | Independent memory-age/device ledger rejects speculative device effects or stale loads. | Store address/data readiness × load alias × MMIO kind × branch squash. |
| CPU09-V012 | Reset with multiple versions of one register, captured values, unbroadcast results, and pending memory. | Reset ownership checker clears map/ROB/stations coherently and rejects old responses. | Version count × station state × result arbitration × reset phase. |

## Recovery and closure

Assign distinct data to successive versions; tests with equal values cannot expose wrong-producer selection. Force tag wraparound, short queue sizes, and result congestion. Cross simultaneous dispatch/broadcast with a squash of either the producer or consumer, preserving the correct older-survivor cases.

Formal targets include map correctness relative to surviving program order, unique ROB ownership, value delivery only to matching source versions, conditional map clear, and oldest-fault precision. Model arbitrary result latency for safety, then use explicit fair-service assumptions for liveness. Check station entries remain eligible after losing arbitration rather than disappearing.

Graduate with inherited architecture/platform suites, all required scenario bins, and [assessment](../../docs/assessment.md). Demonstrate checker rejection of a premature map clear and one missing generation comparison. Archive traces that separate dispatch, issue, completion, broadcast, and retirement, so performance explanations remain testable. See [sources](../../docs/sources.md) for historical and modern references.
