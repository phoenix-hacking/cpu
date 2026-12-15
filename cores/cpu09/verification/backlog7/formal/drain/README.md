# CPU9 reset-reachable six-owner drain certificate

The final composition tool is `tools/cpu09-backlog7-formal-drain.py`. It retains
the original production RTL, source harnesses, invariant, compilation, 51
accepted original queries and 55 exact arithmetic/partition certificates. This
directory supplies only the missing six-owner-drain reachability witness.

The solver consumes the original `cover-10.smt2.gz` byte for byte. An SMT
constraint file fixes only top-level inputs: the alternating MDU/ALU test
program, distinct lifetime-dependent values, both dispatch offers, accepting
execution endpoints, immediate endpoint completion, retirement service, and no
external flush. The original cold reset and transition relation remain intact.
An existence claim can use this legal subset of external schedules. These
constraints are never used by an inductive safety or progress query.

The pinned Z3 4.15.4 solver uses `--logic QF_BV -t 18:19`. This constructs the
original initial predicate, all assumptions and all transitions from state zero
through state eighteen. It skips only the earlier cover checks; it does not
replace the cold reset with a warm state or assume any intermediate state.

The exact input-only constraint text, command, model and constraint hashes,
toolchain fingerprints, solver log and resulting VCD are retained. The portable
validator checks the source cover identifier and independently decodes reset,
all six allocated lifetime tokens, ordered retirement PCs, queue conservation,
peak occupancy, the empty final ROB, and the final youngest-writer values from
the solver trace. A successful process exit alone cannot satisfy the gate.

The final formal record still accounts for all 57 original obligations. The
five expensive safety predicates use their complete previously accepted
partitions and observer-equivalence certificates. No unaccepted attempt, timeout,
or missing clause contributes to the result. Arbitrary safety input timing and
the separately stated fair-service progress assumptions remain unchanged.

```sh
python3 tools/cpu09-backlog7-formal-drain.py run
python3 tools/cpu09-backlog7-formal-drain.py finish
python3 tools/cpu09-backlog7-formal-drain.py check
python3 tools/cpu09-backlog7-formal-drain.py self-test
```

Only `run` requires the original fingerprinted formal toolchain. Portable
`check` and `self-test` revalidate the accepted archive without a solver.
