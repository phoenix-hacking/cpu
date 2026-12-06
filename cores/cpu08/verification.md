# CPU8 verification plan

**Status:** executable RTL and simulation suites are implemented. The [test mapping](verification/tests.md) and [validation record](validation.md) identify executed evidence; the remaining crosses and formal/graduation obligations below stay open. [Lesson](README.md). Inherit [CPU7](../cpu07/verification.md) and all privilege, FP, memory-order, and SMP suites. Out-of-order completion must retain precise architectural retirement.

## Environment

The [SV/UVM environment](../../docs/uvm.md) adds scoreboard-state, operand-capture, FU request/completion, and ordered-completion monitors. Use a dynamic dependency ledger derived from independently decoded instructions, an architectural retirement model, and a separate execution-ownership checker. Delay units independently; identical fixed latencies hide most scheduling hazards. Follow [verification policy](../../docs/verification.md).

| ID | Stimulus and required behavior | Checker / assertion or formal obligation | Coverage |
|---|---|---|---|
| CPU08-V001 | Place independent short ALU work behind a long divide/load and reverse completion order. | Results may complete early but architectural writes follow the ordered completion queue. | Older unit × younger unit × completion permutation × head wait. |
| CPU08-V002 | True RAW chains with consumers arriving before, during, and after producer completion/retirement. | Source-value/age oracle rejects stale ARF reads; selected forwarding/wait policy obeyed. | Source port × producer state × forwarding path × wait length. |
| CPU08-V003 | Repeated writers to one architectural register while first writer remains in flight. | WAW scoreboard rule prevents unsupported multiple-writer allocation and clears ownership only at the defined event. | Writer classes × busy state × simultaneous clear/reallocate. |
| CPU08-V004 | Older instruction waits to capture a source while a younger writer becomes ready; repeat after source capture. | WAR protection/capture checker ensures older operand remains the intended value; captured values stay stable. | Captured/not captured × younger completion × source alias. |
| CPU08-V005 | Oldest long instruction, younger completed add, later fault, then younger completed write/store. | Precise reference checks older-only state at fault and no early ARF/store effect from buffered results. | Fault position × completed-entry pattern × store presence × mode. |
| CPU08-V006 | Fill completion queue with holes; wrap pointers with simultaneous allocate, finish, and retire. | Queue conservation and age checker prove no overwrite, lost completion, or non-prefix retirement. | Occupancy 0/1/full × wrap × completion position × dual events. |
| CPU08-V007 | Complete multiple units when only one result slot/port is available. | Losing units retain result/identity; exactly one completion per accepted operation. | Completing-unit set × winner × stall duration × result signs. |
| CPU08-V008 | Branch squash clears younger producer reservations and occupied units while older work survives. | Age-qualified cleanup checker reconciles scoreboard, completion queue, and FU ownership atomically. | Killed unit/state × surviving older unit × same-cycle allocate/complete. |
| CPU08-V009 | Late result arrives for a squashed operation after completion/FU slot reuse. | Generation ledger forbids stale writeback/wakeup; current owner remains intact. | Unit kind × generation mismatch × reuse distance × output backpressure. |
| CPU08-V010 | Ready operations compete for asymmetric unit capabilities under sustained younger traffic. | Selection compatibility and no-duplicate issue; bounded/fair-service property prevents starvation under stated availability. | Ready mask × eligible ports × age × grant history. |
| CPU08-V011 | Conservative loads/stores and MMIO coexist with dynamic arithmetic scheduling and interrupts. | Memory-order/side-effect ledger verifies unresolved older-store waits and non-speculative device handling. | Memory kind × older unresolved state × interrupt/fault × completed arithmetic. |
| CPU08-V012 | Reset during operand capture, FU execution, result arbitration, and retirement with dirty caches handled by platform contract. | Reset-domain ownership and completion checker eliminates ghost writes without silently discarding committed memory. | Scheduler phase × outstanding response × reset type × reuse. |

## Adversarial closure

Force values of old architectural registers to differ from their pending producers so stale-read bugs cannot pass accidentally. Vary address and store-data readiness independently. Cross every queue-full condition with a redirect, and every FU completion with output backpressure. Use small circular queues to exercise reuse frequently.

Formal proofs cover single writer under the baseline WAW policy, stable captured operands, unique FU ownership, ordered architectural effects, and oldest-fault handling. Prove safety even with arbitrarily delayed unit completion; liveness separately assumes eventual unit and memory service. Cover completion holes before asserting retirement behavior.

Graduation requires all inherited suites and [assessment](../../docs/assessment.md), including a trace of the lesson's precise-fault example. Controlled negative-checker experiments must detect an out-of-order architectural write and a stale late completion. Report scoreboard stall classes and completion-head blocking separately from ordinary functional correctness. Historical and architectural context is in [sources](../../docs/sources.md).
