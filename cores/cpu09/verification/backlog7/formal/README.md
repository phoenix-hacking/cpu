# CPU9 reduced actual-source formal qualification

This campaign addresses the original CPU09-G008 requirement with the production
`cpu09_backend.sv` and its production packages. The DUT is instantiated with two
circular ROB entries; the supplied architectural names are restricted to four
names in each integer/FP namespace and no more than six lifetime tokens are
allocated. Both dispatch/retirement lanes, all five FU ports and every 64-bit
value and token comparison are retained. Physical ring slots are reused, while
64-bit allocation-token exhaustion is explicitly outside this reduction.

The proof is not a handwritten replacement transition system. The same
`STATE_CHECKS` macro defines the current and next invariant. Reset establishes
all 21 conjuncts. Each independent one-step query assumes the entire current
conjunction and proves one next conjunct. Fifteen additional transition
consequences prove captured operand retention, exact matching value delivery,
youngest-older source capture, conditional map clearing, precise retirement,
held requests, live-owner conservation and older-survivor preservation during
early recovery. The data-source oracle scans live dynamic ages rather than
reading the DUT producer map. Fault checks independently prohibit architectural
register/memory/FP-flag effects, complementing the complete retirement projection.

## Initial-state and solver scope

SystemVerilog `int` variables have frontend initialization metadata. An ordinary
one-step BMC with that metadata would constrain head/tail/count and would not
establish induction over arbitrary invariant states. For `step` and `repair`
only, the driver removes initialization attributes before optimization. It
archives RTLIL immediately before and after and verifies that removing only
the exact `init` attribute lines produces the latter byte-for-byte. The emitted
SMT initial predicate must be literally `true`. Reset/base, reachability and
mutation models retain all actual reset state. Exploration logs from outside
this driver are not accepted as proof evidence.

Safety inputs permit arbitrary request backpressure, arbitrary retirement
stalls and arbitrary result latency, data and complete token identities. No
fairness or response-delay bound is assumed for safety. Illegal operation-class
encodings and the declared reduced name/allocation domain are excluded. Query
selectors change only the asserted invariant/consequence. A satisfiable-premise
check accompanies every solver implication. These are inductive safety proofs
over the declared domain, not a bounded number of execution cycles disguised as
an unbounded proof.

## Reachability and negative controls

The 16 reset-reachable source witnesses include completion holes, a fault after
an older retirement, both lanes, multiple live integer and FP versions, held
requests, result contention, stale replies after slot reuse, a younger branch
recovery, a consumer retaining its captured value after producer retirement,
and retiring an older writer while the preexisting map already names its younger
survivor. The FU model retains complete responses until acceptance, including
across flush. Each named cover is separately solved, with the full source-defined
witness vector and state/transition logic unchanged.

Two isolated mutations change the actual backend source: unconditional integer
map clearing and comparison of only one lifetime-token bit. Reset-driven
independent observers must find each intended defect, record a semantic
counterexample, and show `detected=1`. The unchanged production source is then
rechecked for the corresponding map and completed-owner invariants. Compile
failures, solver timeouts and unrelated crashes cannot satisfy these controls.

## Explicit progress contract

For an empty ROB the rank is zero. Otherwise it is `4 * occupancy + head_stage`,
where `head_stage` is 3 before reservation, 2 for a held request, 1 after FU
acceptance and 0 after completion. The reduced rank is at most 11. With no new
allocation it never increases, and an oldest-instruction service event strictly
decreases it. A separate round-robin distance implication proves that a
continuously presented losing response advances toward service on every
arbitration edge. Conservation and payload properties ensure a losing station
or held request remains eligible rather than disappearing.

Progress assumes eventual acceptance of a persistent FU request, eventual
completion of an accepted operation (including its memory service), retention
of responses until accepted, and eventual retirement service. An early branch
recovery suppresses scheduling for one edge. Each accepted branch produces at
most one such interruption, as proved by stable completed identity, and only
six lifetimes can be allocated in this reduction. A full recovery decreases
the nonempty rank to zero. Thus, after the final allocation, fairness gives an
eventual oldest service event whenever work remains, and at most 11 strict rank
decreases drain the ROB. Arbitrarily long finite delays are allowed. This is
not fairness-free progress or a physical-memory wall-clock bound.

## Reproduction and acceptance

The toolchain is pyosys 0.71.post40 (Yosys commit `83320dc12`, including slang),
the same revision of `yosys-smtbmc`, and Yices 2.6.5. Tool hashes and exact commands
are retained in the preparation/results records. The driver expects the existing
repository-local `.tools/formal` installation. These tools and generated build
binaries are not part of the committed proof archive.

```sh
python3 tools/cpu09-backlog7-formal.py run --jobs 2
python3 tools/cpu09-backlog7-formal.py check
python3 tools/cpu09-backlog7-formal.py self-test
```

`--resume` reuses only records whose complete source fingerprint, model identity,
command, log and outcome still validate. Every new solver execution records the
actual raw model path, size and digest immediately before and after use, matched
to the retained compressed archive. Portable review requires no local simulator
or solver installation. The final closure requires every named proof, cover,
mutation and repair; a partial campaign remains open.
