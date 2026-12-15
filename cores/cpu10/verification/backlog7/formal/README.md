# CPU10 reduced actual-source formal qualification

Work in progress: the source harness and driver are checkpointed incrementally.
CPU10-G008 remains open until every listed proof, nonvacuity witness, defect
counterexample and repaired-source query is present and independently accepted.

The reduction instantiates the unchanged `cpu10_backend.sv` with two circular
ROB entries and 34 physical registers in each namespace. It retains all 32
architectural mappings and full 64-bit register values and token comparisons.
Four architectural names per namespace are active; other names remain at their
reset mapping. Six allocation lifetimes exercise physical reuse without claiming
proof of 64-bit counter exhaustion. Both allocation and retirement lanes and
all five execution ports remain in the production transition.

`properties.sv` defines the same current-state and next-state invariant. The
reset query establishes it, and each one-step induction query assumes the full
current conjunction and proves one next conjunct. The production transition is
elaborated by slang/Yosys; no handwritten behavioral replacement is accepted.
Initialization attributes are removed only for the arbitrary-state induction
model, and before/after RTLIL is retained to verify the exact transformation.
The emitted induction initial predicate must be literal `true`.

The invariant covers circular order, accepted-owner identity, committed map
uniqueness, full physical conservation, youngest-older source physical names,
stored owner generations, durable readiness, held operands, and permanently
reserved integer zero. Transition consequences cover atomic accepted prefixes,
new source/stale mapping order, protected-value retention and exact writeback,
stale physical release, committed state, recovery survivors and live-owner
conservation. Request, result and retirement stalls are unconstrained in safety;
responses retain their full symbolic token, data, fault and metadata fields.

Eventual drain uses a separate finite rank and round-robin distance argument.
It assumes eventual acceptance of a persistent FU request, eventual completion
of each accepted operation, response retention until accepted, and eventual
retirement service after the last allocation. This does not impose bounded
response latency on safety or claim progress without fairness.

The expected toolchain is pyosys 0.71.post40 (Yosys `83320dc12`), that revision's
`yosys-smtbmc`, and Z3 4.15.4. Each query is bound to its exact source files,
elaborated model, command, raw solver log and outcome. Simulator/formal tool
installations and ordinary build outputs stay outside the committed archive.

```sh
.tools/cpu10-formal/bin/python tools/cpu10-backlog7-formal.py prepare
.tools/cpu10-formal/bin/python tools/cpu10-backlog7-formal.py queries --jobs 1
python3 tools/cpu10-backlog7-formal.py check
```

The intended final `check` and `self-test` commands require all campaign records;
partial artifacts are never represented as closure.
