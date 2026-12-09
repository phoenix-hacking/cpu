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
FU. Issue and commit ready may stall arbitrarily before cycle12. From cycle12 the
service is fair: an available service register accepts issue and retirement is
ready; every accepted issue supplies its immutable result on the next cycle and
retains it until acceptance. Flush cases flush at cycle6. The independent public
interface ledger checks accepted allocation ownership, unique same-edge and
later issue, payload and operands, held-request immutability, retirement and live
ownership, reuse and complete drainage by cycle30. Every safety query spans all
32 states (0 through31). Six covers establish nonvacuity per positive case.

Observer selection removes only native assert statements from temporary source
copies and records each verbatim. It never changes DUT dataflow, state widths or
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
cursor values are independently proved without assumptions, then checked by an
exact interior-state corruption control. Only those proved equalities are
imported into the full model. Archive validation regenerates this cone and every
constraint from the archived full SMT model.

Run `python3 cores/cpu14/verification/formal-issue/run.py` after the original
`formal/bootstrap.sh`. Run `python3 tools/cpu14-formal-archive.py` to revalidate
both archived suites without a solver installation. Finite reduced bounds and
the stated service premise are explicit limits; this is not an unbounded whole
CPU theorem.
