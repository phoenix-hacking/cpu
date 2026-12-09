# CPU14 accepted-issue formal supplement

This suite instantiates the actual `cpu14_qualified_backend`, predictive delivery
fabric and completion buffer. It complements, and does not replace, the original
17 actual-RTL component proofs, 98 covers and two exact checker negatives.

Four cases cross centralized / clustered placement with normal slot reuse /
flush and slot reuse. Each uses two ROB entries, dispatch width two, 33 physical
registers per namespace and two banks. Four lifetime ALU owners read architectural
registers 1 and 2; source delivery, reservations, issue selection, result staging,
retirement and slot reuse are production RTL. No destination allocation, memory,
fusion or arithmetic execution theorem is claimed by this issue-only supplement.

The environment supplies finite ingress and a one-entry completion service per
FU. Issue and commit ready may stall arbitrarily before cycle12 in normal cases
and before cycle18 in flush cases. From the respective threshold the service is
fair: an available service register accepts issue and retirement is
ready; every accepted issue supplies its immutable result on the next cycle and
retains it until acceptance. Flush cases flush at cycle6. The arbitrary-service
window extends beyond post-flush operand delivery, so the held-request cover can
exercise an offered request before service becomes mandatory. The independent public
interface ledger checks accepted allocation ownership, unique same-edge and
later issue, payload and operands, held-request immutability, retirement and live
ownership, reuse and complete drainage by cycle30. Every safety query spans all
32 states (0 through31). Six covers establish nonvacuity per positive case.

Observer selection removes only native assert statements from temporary source
copies and records each verbatim. Two exact-hash reviewed observer-only blocks also
omit their dead local bookkeeping; neither assigns DUT state or outputs. This
avoids needless frontend work. Selection never changes DUT dataflow, state widths or
transitions and never adds an assumption. The selected issue harness carries25
independent assertions; exact lowering of the runtime retirement loop contributes
one additional asserted premise. The intentional duplicate-issue observation
control disables only the normal-drain assertion and must fail exactly the
unique-issue assertion. It earns no positive safety or cover credit.

The frontend cannot lower the first dynamic write to an unpacked struct array.
The temporary source replaces it with guarded static writes for all slots.
Other exact frontend lowerings are shared with the unchanged original runner.
Tool/source preflights verify the relevant semantics before accepting a run.

For tractable solving, the runner mechanically extracts the autonomous delivery
cursor dependency cone from each same-case emitted SMT model. Its declarations,
initial conditions and next-state equations are copied, never rewritten. All32
cursor values and cycle=state-index are independently proved without assumptions, then checked by an
exact interior-state corruption control. Only those proved equalities are
imported into the full model. A second same-case auxiliary proof establishes a
conjunction of production-register constant-bit facts conditional on cycle!=0.
The candidate generator reads only original initialization and transition
expressions. Actual solver queries prove initialization, both exhaustive reset
and active induction cases, three satisfiable antecedents and an exact one-bit
PRF corruption counterexample. Exact finite-object alpha expansion removes only
state-function syntax from these two-state queries; the original equations stay
identical. Only the conjunction actually proved is imported into the full32-state
main model. No assertion or cover expression becomes an assumption.

The main solver uses an equivalent full-width state encoding. State0 remains
unrestricted. At states1 through31 each proved production register is represented
by a fresh variable of its original width, with only the proved bits fixed and
every unknown bit passed through. Separate actual solver queries establish that
this encoding preserves unknown bits, has exactly the proved bits in its range,
and is the identity for every state satisfying the invariant. The last fact
establishes that every legal original trace is represented, which is essential
for safety proofs. A concrete bad-mask control must produce raw1, correct0 and
corrupted1 for an original zero PRF register.

The pinned SMTIO implementation expands every original combinational function,
initial condition, transition and property. A streamed congruence certificate
records each exact source-function application and identifies its actual generated
definition in the complete compressed input sent to Z3. Archive validation
reconstructs each expression through previously checked dependencies, checks
every generated definition in exact order, and rejects missing or extra definitions.
Each original declared field/state pair has exactly one generated variable;
repeated expansions of pure functions retain the same checked field dependencies.
The wrapper changes no original function body, property, state width or bound.
Only parser whitespace artifacts and the pinned driver's exact cover-vector
bookkeeping forms receive explicit syntax handling.

Every accepted cover and duplicate-issue counterexample also records every
original declared state field and input, including fields hidden from VCD.
The pinned trace hook only reads values: one batched get-value request captures
the complete trace from a single solver model, checks exact returned expression
identity/order/count and all value widths/types, and introduces no declarations.
An independent SAT query substitutes those complete concrete assignments into
the untouched original initialization, transition, hierarchy, assumption and
property expressions. Only syntactically identical ground expressions are
shared. No mask, cursor equality or invariant assumption enters this lift.
Each claimed original target must evaluate true in that actual solver query.
Archive validation regenerates every candidate, equation expansion, constraint
and witness check from the archived full SMT model. These auxiliary lemmas and
controls earn no primary safety, cover or checker-negative credit.

Run `python3 cores/cpu14/verification/formal-issue/run.py` after the original
`formal/bootstrap.sh`. Run `python3 tools/cpu14-formal-archive.py` to revalidate
both archived suites without a solver installation. Finite reduced bounds and
the stated service premise are explicit limits; this is not an unbounded whole
CPU theorem.
