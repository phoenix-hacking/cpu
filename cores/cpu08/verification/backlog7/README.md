# CPU8 original graduation and reduced formal qualification

This supplement preserves the original CPU08-G007/G008 requirements. It adds
executed, source-bound proofs of the production scoreboard transition system,
a reproducible trace of the lesson's four instructions, and separately reported
scoreboard/head stalls. All twelve original scenarios, six other advancement
gates and the separate real two-hart SBI/Linux qualification remain mandatory.

## Reduced formal domain and actual source

`formal/properties.sv` instantiates the unchanged production `cpu08_backend`
with two circular entries, both dispatch/retirement lanes and all five real FU
ports. Four architectural names in each integer/FP namespace and six allocated
lifetimes form the declared reduction. The datapath, retirement data, PCs,
response tokens and identity comparisons remain 64 bits. The production package
and backend are read directly by the SystemVerilog frontend. No behavioral
replacement scoreboard or manually rewritten transition system is proved.

Only instruction-class legality and this finite name/epoch domain are constrained.
All response data/identities, FU request readiness, commitment and flush inputs
are otherwise symbolic. Safety makes no completion-delay, memory-delay, request
service or retirement-service assumption; a unit may withhold completion forever.
This proves the reduced structural mechanism, not every queue depth, every
architectural name, ISA arithmetic semantics, or unbounded allocation-token wrap.
The inherited execution and interface campaigns separately check actual arithmetic,
protocol retention, full names and the default eight-entry implementation.

Reset establishes the complete state invariant. Twenty-two independent one-step
implications prove that *the same conjunction* is inductive. Twelve consequences
then prove captured-operand stability and exact producer-value capture, stable
instruction identity, one outstanding writer per namespace/name, one FU request
owner, head-only serial authorization, ordered architectural effects, oldest-fault
suppression/recovery, zero-register behavior and the progress lemmas. Splitting
queries changes only which conjunct is asked; every query consumes the same
compiled actual-source model and full inductive premise. A full-width symbolic
response can be stale or malformed; it cannot update architectural state early.

`formal/cover.sv` supplies a protocol-correct symbolic FU environment and eight
small instruction classes. Reset-reachable witnesses include a completed younger
entry behind an unfinished head, an oldest fault after an older retirement,
fault recovery with younger work launched, both lanes, WAW stalls, FU request
backpressure, conflicting responses, stale responses after flush/reuse, FP issue,
all six owners retired, younger-branch recovery and a consumer retaining its
captured producer value after producer retirement. The cover suite is executed
before the ordered-effect proof is accepted. Covers establish reachability; they
are not substituted for inductive safety.

Three isolated mutations of the actual production source remove WAW exclusion,
write a younger completion directly to the architectural file, or accept only a
recycled slot identity. The independent reset-driven negative observer must find
each defect. The unchanged source is then replayed through reset and the three
corresponding invariant/effect obligations. Raw generated models, compiler logs,
solver commands/results and witness traces are retained; generated tools and
simulation binaries are not committed.

## Explicit eventual-service progress contract

The rank of an empty queue is zero. Otherwise it is `4 * occupancy + head_stage`,
where the oldest entry's stage is 3 (not reserved), 2 (FU request held), 1
(launched, result pending), or 0 (completed). Its maximum in this reduction is 11.
The proved transition implications show that, on any edge without a new accepted
allocation, this natural-number rank never increases, and that a head service
event strictly decreases it. A separate proof shows that every continuously
presented unaccepted result moves strictly closer in the five-port round-robin
order. Stable held requests and oldest operand readiness are proved separately.

The liveness statement assumes eventual acceptance of each persistent FU request,
eventual completion of every accepted operation (including its memory service),
retention of a completed response until acceptance, and eventual retirement
service. These are explicit environment fairness obligations, not safety
assumptions and not assertions that physical memory never fails. Under these
conditions a nonempty queue eventually obtains a head service event; the rank
then decreases. With no more accepted allocations, at most eleven such strict
rank decreases drain the reduced queue. The finite six-allocation epoch ensures
an eventual last allocation. Arbitrarily long finite delays are permitted; no
particular wall-clock bound or fairness-free progress is claimed.

## Lesson trace and assessment

`lesson_trace.sv` runs the exact decoded instructions `div x5,x6,x7`,
`add x8,x9,x10`, `ld x11,0(x12)` and `addi x13,x0,1` through the production
four-entry backend. It first commits distinguishable architectural operands and
old x13=99, then completes the younger add and addi while the divide is pending.
An independent ordered ledger checks every retirement and all 32 architectural
integer registers after every edge. The load response carries cause 13. CPU8's
conservative serial service waits for the load to become oldest before presenting
that response; the trace does not claim speculative page-walk service. It exposes
precise state: x5=12, x8=16, x11=0 and x13=99 at the load fault. The load page-fault
metadata is injected at the checked execution boundary; actual VM translation is
covered by inherited whole-core/ISA suites, not replaced by this teaching trace.

The original backend and native regression archives already include independent
out-of-order architectural-write and stale-completion checker negatives. Their
complete source, run and diagnostic bindings are rechecked at qualification.
The inherited finite products cover independent source/address/data readiness,
queue-full and redirect interactions, all completion-port backpressure, precise
faults, serial/MMIO ordering and reset/lifetime reuse. Controlled workload metrics
are reused only after their portable checker verifies identical instruction and
retirement traces against the prior concurrent/serialized experiments.

The assessment report binds each of the six mandatory advancement gates from
`docs/assessment.md`, all twelve scenario rows, formal qualification and Linux
qualification. RAW wait cycles, WAW blocked lanes, full-queue blocked lanes,
completion-head wait cycles and out-of-order completions are reported separately;
lane counts and cycle counts are not summed. Mechanism/history, limitations,
independent checker failures, measured utility/resource pressure, and this
annotated trace together supply the original assessment categories. This is not
physical timing/area signoff or unrestricted ISA certification.
