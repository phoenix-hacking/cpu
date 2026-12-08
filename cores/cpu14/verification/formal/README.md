# CPU14 reduced actual-RTL formal qualification

This campaign elaborates the actual `cpu14_completion_buffer`,
`cpu14_delivery_fabric`, `cpu14_bank_arbiter`, and wave-three
`cpu14_predictive_fabric`. The original RTL and all its immediate assertions
remain in the model. The formal wrappers add independent owner/value ledgers,
event timing obligations, resource checks and bounded progress assertions.
These are separate reduced component proofs, not a monolithic backend proof or
an unbounded theorem about every CPU14 configuration.

```sh
sh cores/cpu14/verification/formal/bootstrap.sh
python3 cores/cpu14/verification/formal/run.py --timeout 600
python3 cores/cpu14/verification/formal/test_runner.py
python3 cores/cpu14/verification/formal/run.py --validate
```

The pinned Slang/Yosys and Z3 flow is inherited from CPU13. Before any proof is
accepted, Z3 must pass the retained nested concat/extract arithmetic regression.
The runner checks source and tool identities, ordered source inventories,
parameters, bounds, exact commands, all safety steps, every cover, the emitted
SMT model and solver-emitted VCD witnesses. `QF_BV` uses fully mapped memories;
array-bearing models are rejected. No unknown, timeout, crashed solver, partial
bound or unreachable cover qualifies as a pass. A partial case selection does
not write the aggregate certificate. The certificate includes a byte-verified
archive of every accepted model, log, generated source, receipt and witness.

## Cases and explicit progress premises

| Family | Reduced configuration | Bound | Assertions and concrete reachability |
| --- | --- | ---: | --- |
| Completion | Two producer queues, depth one, four named owners; one/two outputs; ordinary, inclusive recovery and flush | 15 | Exact retained values and metadata, no duplicate offers/acceptance, owner conservation, held results, duplicate/stale ingress, backpressure, kill, drain |
| Base operand fabric | One three-source consumer, two physical indices per integer/FP namespace, one bank, two replicas; central/banked/clustered | 24 | PRF/replica value consistency, actual read and directed-link admission, independent pending-transfer ledger, exact capture edge, partial capture, cancellation and physical-generation reuse |
| Bank arbitration | Three requesters, two banks, one/two read ports | 12 | Grant/request compatibility, per-bank capacity and exact counts; persistent requester service within three opportunities |
| Predicted operand fabric | One consumer, one used source, two physical indices, one bank; local/remote predictions and five response classes | 21 | Prediction ownership/timing, no readiness before validated data arrival, correct payload, explicit missing/fault/owner/recovery cancellation, no variable-latency prediction, later durable update and reused-owner capture |

### Completion

The two ingress-valid bits and output-ready bits are arbitrary before cycle
eight; values are arbitrary 64-bit inputs. Both producers offer the same
successive tokens 1–4 in cycles 1–4, then repeat tokens 1/2. This creates
simultaneous duplicates, queued duplicates, held offers and finite queue
pressure without imposing a DUT-derived reference queue. Each accepted first
owner/value enters an independent pending ledger; an accepted durable result
must match it exactly. Completed/killed owners cannot acquire another durable
result. The recovery cases use a fixed cycle-six age cut or flush.

The progress premise is explicit in the stimulus: no new ingress from cycle
eight, and all surviving output offers are continuously accepted from then on.
The pending ledger and actual occupancy must both be empty by cycle thirteen.
This does not prove progress when a receiver permanently refuses acceptance,
nor arbitrary-capacity completion fairness. Six covers per case require real
acceptance, holding, duplicates, backpressure, completion or killing, and a
fully drained nonempty history.

### Base fabric

Two integer sources share x1; the third uses ordinary FP f0. Initial external
write delays are arbitrary within 0–3 cycles, and four initial/reused values
are arbitrary 64-bit inputs sampled at reset. The model chooses finite source
and consumer identities independently. A public launch is accepted by the
reference ledger only after checking its consumer, generation, value, type,
resource count and independently calculated due edge. An outstanding transfer
must arrive exactly at its deadline or emit an explicit cancellation; readiness
and captured values must match the ledger, including physical-name reuse.

The clustered cancellation case kills the first consumer during a pending
route. The generation case rewrites x1 and f0 after their old value has become
available, retains the old consumer's captured values, and gives a second
consumer the new generation. The second consumer reads the actual stored
replicas. Local/remote latencies are two/three cycles. Required initial writes
arrive no later than cycle seven; active consumers are held long enough for the
real rotating admission policy. These bounded availability and stable-owner
premises justify the cycle-twelve and cycle-twenty-one progress assertions.
This is one consumer's three-source contention scenario, not an arbitrary
window-size proof. Six covers per case require bypass, PRF traffic, waiting or
two-port access, partial capture, completion/cancel/reuse and second-owner capture.

### Bank arbitration

Requests and the other requesters' bank choices may change arbitrarily every
cycle. Requester zero has a fixed bank. Its wait counter advances only on
consecutive requesting, ungranted cycles and must remain below three. The
actual component has fixed positive read capacity every cycle, so no external
ready assumption is needed. The proof establishes this reduced round-robin
component's service bound; it is not a scheduler-unit availability theorem.
Four covers require full contention, a real loser, eventual service after a
wait and simultaneous bank/port use.

### Predicted fabric

The wrapper drives an accepted ALU producer at cycle five and, depending on the
case, supplies its data at cycle six, omits it, faults it, replaces the physical
owner, or recovers its consumer. Another case accepts an MDU producer and
requires no deterministic prediction. The two payloads are arbitrary 64-bit
inputs. Every reservation must name the exact owner and next result edge; a
successful arrival must use that checked result value. The promise alone
cannot set source readiness or modify the PRF snapshot. Failed promises must
report the exact reason, and later new-owner durable data must still be
collectable. The wrapper observes actual prediction, launch and arrival
interfaces and uses an independent pending-data ledger. The response schedule
is the explicit single-cycle ALU timing contract under test; variable latency
is excluded rather than assumed to meet that contract.

The seven cases cover local and remote success, missing response, response
fault, changed physical owner, consumer recovery, and variable-latency
exclusion. Each has six reachability goals. This proves the named finite
prediction scenarios with one used source; full competing reservations and
cluster placement interactions remain simulation/integration obligations.

## Exact checker negatives

Two separate jobs deliberately invert one bit of the expected completion or
predicted-transfer value. They run the unchanged actual DUT. Acceptance requires
Z3's `FAILED` result, exit code one, exactly the named source assertion failing,
and its concrete counterexample. An unrelated assertion, vacuous assumption,
solver error or missing trace is rejected. Negative jobs do not contribute
positive safety or reachability cells.

The Python acceptance tests consume actual completed proof records and mutate
source/bound/tool/logic/log/model/witness/lowering metadata in memory. Python
only orchestrates tools and validates evidence; all hardware behavior and
independent value/ownership models are SystemVerilog.

## Recorded frontend lowering

The installed frontend cannot elaborate postfix updates to dynamically indexed
unpacked integers. Standalone `array[index]++` statements are replaced by the
equivalent `array[index] = array[index] + 1`; no expression consumes the old
postfix value. The completion buffer's selected-queue update is expanded into
guarded static cases over its declared producer range. Its unchanged selection
loop makes the index either -1 or a valid producer index, so this preserves all
updates without assuming a bound or removing an assertion.

Every exact original/replacement pair and occurrence count is recorded in the
case receipt, and generated text is re-derived and checked during validation.
Unrecognized concurrent assertions fail closed. No behavioral source is edited
to suit the formal frontend.
