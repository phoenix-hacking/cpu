# CPU15 selective-replay planner prototype

This isolated SystemVerilog component computes a conservative replay and
retain mask for a bounded, quiescent integer instruction window headed by
the failed load. It starts from the verified root token, follows
transitive producer-consumer dependencies, and never puts a dependent
instruction in the retain mask. Another redirect, a malformed owner graph,
an unsafe entry, an unsettled pipeline, or a non-integer younger operation
forces inclusive fallback.

The independent, age-ordered test oracle checked 512 shuffled-slot graphs
and 4,608 reject boundaries, including a separate maximum-depth chain of
15 dependency edges. Actual truncated-depth and omitted-quiescence mutant
builds failed their intended checks. This is a component prototype, not a
claim that the running CPU uses selective replay.

## Required production connections

A caller must bind tokens to the actual ROB owner, establish that operands
sourced before the window are committed, and drive the safety inputs from
the real ordering, fusion, fault, and completion state. Before applying a
mask, the core must freeze admission and retirement, drain or invalidate
obsolete results, revoke the affected destinations, retain independent
results, and reissue with distinct ownership. Tests must then show correct
retirement, no stale responses or speculative stores, and no reexecution
of the retained independent work. The production profile still uses its
verified inclusive replay path.

[Receipt](receipt.json) binds the isolated sources and executable
identities. Validate existing evidence with `python3 verify-receipt.py`,
or build the three separate models using `run-selective-plan.sh`.
