# CPU15 fill lifetime and LSQ store formation

These are two source-checked induction projections of exact candidate
6468285166334f80b05d4eead917baf05ac46f52, not a full-core formal run.
The script checks the actual RTL transition and connection anchors and
records the exact source digests.

1. The controller's count starts at zero, only admits owners in EXPLORE,
   and cannot leave DRAIN while older exploration owners remain. Its
   accepted nonordinary responses are therefore confined to EXPLORE
   or DRAIN, including the zero-latency admit/return case. Connecting
   an adapter fill to that accepted event uses the existing core
   adapter-to-controller matching assertion as a premise.
2. The real LSQ can retain a stalled store request. The runahead
   barrier prevents any *new* store formation. The no-held-store
   invariant is preserved across the active interval if the registered
   slot is store-free when runahead starts, with both reset domains
   released. A preexisting blocked store remains a SAT counterexample
   to the unconditional implication.

Six UNSAT checks and three reachable projections or negative controls
separate these properties. This does not prove the core's entry slot is
always clean: the outstanding older-store and ROB-head history needed
for that integrated premise is not modeled. It does not prove full
CPU15 stage sign-off.

    python3 check.py /path/to/exact-candidate /path/to/z3 /path/to/output
