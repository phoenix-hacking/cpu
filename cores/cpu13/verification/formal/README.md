# CPU13 bounded checks of the implementation

These jobs elaborate the actual CPU13 fusion matcher, fused execution unit,
backend, and decoded-operation cache. They retain the RTL's own assertions and
add independently constructed SystemVerilog observations at public interfaces.
The manifest enumerates finite bounds and reduced configurations. Passing these
jobs is not an unbounded or whole-core proof.

Run the pinned tools and all cases with:

```sh
cores/cpu13/verification/formal/bootstrap.sh
python3 cores/cpu13/verification/formal/run.py
python3 cores/cpu13/verification/formal/test_runner.py
python3 cores/cpu13/verification/formal/run.py --validate
```

CPU13 uses pinned Z3 4.15.4 for the SMT solver. A small independent arithmetic
regression is checked before any proof is accepted: two 64-bit increments
inside nested concat/extract expressions cannot turn 3 into
`0x8000000000000005`. During development the previously pinned Yices 2.6.5
package returned SAT for this impossible equality, while Z3 returned UNSAT.
The minimized query is retained as `counter_concat_regression.smt2`; no CPU RTL
was changed to accommodate that tool failure. All CPU13 cases are regenerated
under Z3 and bound to its executable identity. The runner explicitly selects
`QF_BV`: `memory_map` removes arrays and SMTBMC `--unroll` removes state-function
applications. Array-bearing models are rejected before solving. This selects
the solver's bitvector strategy without changing the state equations, properties,
assumptions or bounds. The exact elaboration, safety and cover commands are
validated on reuse, including solver, logic, bound and property inventory. Earlier Yices CPU13 results do
not qualify as accepted evidence.

The runner binds each accepted result to the complete ordered source inventory,
case parameters and bound, tool file identities, the emitted SMT model, exact
assertion lowering, safety and cover logs, and solver-emitted VCD witnesses.
Every listed cover must have a concrete witness within its bound. The safety
log must check both assumptions and assertions at every step. A partial case
selection never writes the aggregate completion certificate.

## Fusion execution

Four cases cover original lengths 4/4, 4/2, 2/4, and 2/2. Actual `cpu08_decode`
instances canonicalize the original LUI/C.LUI and ADDI/C.ADDI encodings. The
reference independently extracts and sign extends the raw immediate fields;
it does not use the DUT's matcher predicate or arithmetic expressions. Original
instruction metadata remains in the complete accepted owner record.

The destination, immediates, eligibility perturbation, enable and single-step
controls, request valid, and both response-ready inputs are arbitrary on every
cycle. No fairness assumptions or input-stability assumptions are needed: the
execution unit samples one eligible request at its acceptance edge. Deliberate
eligibility perturbations cover ADDIW, destination/source mismatch, a PC gap,
privilege mismatch, faults, serialization, incorrect predicted fallthrough,
non-ALU metadata, floating-point source metadata, suppressed destination writes,
and interrupt metadata. The independent predicate rejects x0 and illegal C.LUI
forms as well.

A separate two-obligation ledger proves exact response ownership, both values
and successor PCs, complete result metadata, held-result stability, no loss or
duplication, and two accepted original completions per execution operation.
The six covers require an eligible request, a rejected original pair, both
responses stalled, each asymmetric response order, and two fully drained pairs.
The bound is 14 steps for each length combination.

## Fusion retirement and recovery

Three cases instantiate the actual backend with two ROB entries, width two,
34 integer physical registers and 33 floating-point physical registers, together
with the actual fused executor. One canonical pair writes x5 with arbitrary
20-bit LUI and 12-bit ADDI immediates. Request admission, each result's visibility,
commit readiness, and single-step after allocation are arbitrary. The replay
cases allow one inclusive replay at the first or second member. No `assume`
statement limits those handshake or replay choices.

An independent two-owner ledger checks allocation identities and intra-pair
source ownership, original-instruction issue/completion/retirement counts,
original PCs/raw encodings/lengths/orders, exact intermediate and final values,
and committed x5 after every edge. If recovery dissolves an unaccepted pair,
the only possible ordinary request is its surviving LUI; a small independent
SystemVerilog responder supplies that original operation. The backend's full
PRF conservation and generation assertions remain active.

The six covers per case include allocation, actual fused acceptance, both
responses stalled, the intermediate first retirement with late single-step,
and either both retirements or accepted-pair recovery and stale-result drain.
The bound is 18 steps. Physical-name reuse across additional allocations and
all four dispatch-lane positions are separately exercised by
`tb/cpu13_fusion_backend_tb.sv`; the reduced formal scenario does not claim a
general allocator lifetime theorem.

## Decoded-operation cache

Seven cases instantiate a one-set, one-way actual decoded-operation cache.
Two original instruction encodings are arbitrary and constrained to remain
stable while the deterministic request schedule exercises their reuse. Dynamic
rounding mode remains arbitrary every cycle. Fresh independent `cpu08_decode`
instances provide the full architectural uop oracle, including mixed 16/32-bit
lengths, illegal encodings, FP enable, current privilege and dynamic rounding.
An independent resident/pending ledger derives identities and ownership from
public inputs and events rather than DUT storage.

The code-visibility case selects a changed byte version after invalidation
(raw0 bit1 and raw1 bit20), derives lengths from that current version, rejects
the obsolete pending fill, and requires a hit on the changed version. The
original symbolic inputs remain stable; this is one explicit code-update
schedule, not arbitrary self-modifying-code timing.

The cases cover normal install/replacement, code visibility invalidation,
translation/privilege/FP-enable context changes, recovery cancellation, frontend
epoch changes, joint reset, and disabling the cache during a pending fill.
Each case has six covers at a bound of 18 steps. The schedule and one-set,
one-way capacity are explicit reductions; they do not establish arbitrary
associativity or an unbounded refill protocol.

## Assertion preservation

The pinned Slang frontend needs the repository's nonoverlapped concurrent
assertions spelled as clocked `$past` assertions. The runner recognizes only
`@(posedge clk_i) disable iff(!rst_ni) A |=> B`, replaces `$stable(x)` with the
corresponding equality to `$past(x)`, and preserves the reset guard and failure
clause. Unknown temporal syntax or a changed property inventory fails closed.
There is one source property in the dual-result execution unit and two in the
backend (ordinary held requests and the fused held request); generate-loop
instances are retained. All immediate assertions remain intact.

The backend's runtime `repeat(retire_number)` is lowered to a width-bounded
loop with an added assertion that the original count is between zero and WIDTH.
That bound is asserted, never assumed. No datapath behavior or safety assertion
is removed. Original and transformed text are recorded in each case result.

The evidence acceptance tests require an actual completed hardware case, then
check stale-source, bound, log, model, witness and lowering mutations. They also
exercise the pinned solver's incremental protocol. Python performs only tool
orchestration and evidence validation; every CPU/reference behavior is written
in SystemVerilog.
