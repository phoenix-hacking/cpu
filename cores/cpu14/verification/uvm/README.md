# CPU14 qualification UVM environment

This environment drives the actual `cpu14_qualified_backend` with six rename/retirement lanes, a sixteen-entry ROB, forty physical registers in each namespace, four banks and two read replicas. The reduced PRF capacity makes integer/FP register shortage independently observable before the ROB fills. The CPU14 whole-core campaign separately uses its declared full-core capacities and real execution units.

## Driver, observations and independent checks

`cpu14_matrix_sequence` submits the retained baseline campaign, 412 legal rename/alias/resource/fault cases and 180 scheduling/availability/skew/dependency cases. A sequencer and `cpu14_command_driver` send those commands through `cpu14_qualification_if`; the SV harness performs the actual clocked dispatch, unit and completion handshakes.

The harness's dependency/version/lifetime ledger derives each expected source from accepted program order. It evaluates synthetic FU results from those independently retained operand values. It checks physical ownership, maps, source generation, captured data, result ingress versus durable acceptance, and the ordered retirement/fault boundary. These FU operations intentionally use distinguishable opaque arithmetic rather than implementing a second ISA execution unit. The separate actual-core interpreter campaign supplies ISA-level checking.

`cpu14_passive_monitor` publishes immutable snapshots of accepted DUT edge events. `cpu14_protocol_scoreboard` independently tracks accepted allocation, single issue, compatible ports, the synthetic FU result formula, retained producer ingress, exactly one durable output and retirement after completion. It filters dead owners using the public recovery boundary. It does not read private DUT queue state or call a DUT transition helper. The native lifetime ledger additionally checks register-map and free/busy conservation, which the public protocol scoreboard alone cannot establish.

The command interface never supplies expected datapath values to the DUT. Its completed-case fields are published only after the corresponding observed prefix, fault/survivor and drain checks succeed. The UVM driver waits for completion and gives passive observers a clock boundary before changing the next command.

## Coverage semantics

The legal rename domain is explicitly enumerated in [the backend domain manifest](../wave3-domains-backend.json). An alias involving multiple instructions cannot occur when fewer than two lanes are accepted. A fault can occur only within the admitted prefix. Encoding those legal tuples as ordinary bins avoids counting impossible Cartesian combinations as missing tests. Every legal point is crossed with centralized, banked and clustered operation.

The scheduling domain covers five actual ready-set classes, all-enabled or one temporarily unavailable asymmetric execution port, three actual queue-load skews, and independent versus dependent streams. Each target has a finite service requirement. Fairness is explicit: the unavailable port returns after the declared hold; units eventually return; retirement and completion are eventually released. No eventual-issue claim is made while the only compatible execution port is permanently unavailable.

Other covergroups sample accepted dispatch/retirement width, compatible issue port/class, actual data-route kind and latency, source position, bank and read replica, durable atomic replica broadcasts, and observed producer/bank/remote retry reasons. Ordinary, ignored and illegal bins have separate meanings: a hit illegal bin is failure, never a coverage target. Only successful positive executions may contribute to a merged coverage result.

## Adversarial checks

`+MUTATE_UVM_DURABLE` corrupts one observed retained result before the ordinary UVM value check. The required signature is exactly `CPU14_W3_UVM_DURABLE_VALUE`, with one UVM fatal, zero UVM errors and no successful completion report. `+MUTATE_UVM_EARLY_DURABLE` adds a first-ingress-to-durable observation on the same edge and must trigger exactly `CPU14_W3_UVM_EARLY_DURABLE`. Durable outputs are checked against the pre-edge staging ledger before new ingress is applied. These are checker-adversarial tests, not RTL mutants.

The inherited native harness negatives retain source-lifetime, recovery-leak, early-busy-clear, transport-value, event-counter and replica-mask detection. Separate operand and completion fixtures add exact lost-collector and retained-completion-value negatives. Their native fatal identities are recorded in their manifests and must not be accepted as generic crashes.

The declared `+MUTATE_BUSY` execution reuses this UVM binary but expects the native lifetime checker identity `CPU14_W3_BACKEND_EARLY_BUSY_CLEAR`. Its explicitly declared native failure protocol requires a native fatal exit, the exact checker envelope, no UVM error/fatal or successful completion, and no contributed coverage. The injected observation clears a live destination's busy state after buffered ingress and before any durable acceptance.

The positive UVM marker is `CPU14_W3_UVM_PASS`; it records seed, topology, steering, completed matrix counts and independent protocol observations. A source-bound runner must validate its native binary, tools, source inputs, commands, logs and coverage database before using it as evidence. The existence of this environment or an executed point count is not by itself CPU14 graduation.
