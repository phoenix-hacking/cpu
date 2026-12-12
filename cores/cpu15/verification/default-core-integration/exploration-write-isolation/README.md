# CPU15 exploration requests are read-only at the adapter

In this exact release candidate, slot 0 carries normal traffic. Instruction-fetch and runahead exploration own distinct nonzero slots. The adapter forms each of those requests as a read with zero write data, takes its output payload from the held slot, and changes no stored request payload when canceling exploration. A bounded-slot transition projection proves this invariant from reset and through admission and release, including when a canceled request is still waiting to leave.

The ordinary slot can still send writes. Changing a nonzero-slot admission into a write makes the intended negative check satisfiable. The connected runahead engine sends fetch and prefetch requests; its exploratory stores are sent to the internal temporary store, checked separately in the finite native runs.

This proof is conditional on valid-slot ownership and an admitted free exploration index. It covers the adapter boundary, not normal coherent traffic, downstream cache state, or the integrated temporary-store byte-history cross. It does not close V006. Run `python3 check.py /path/to/pinned-candidate /path/to/z3 /path/to/output` to verify source forms and reproduce the projection.
