# Actual CPU15 instruction-window observer

Two native six-wide CPU15 runs fed the isolated selective-replay planner
from the actual policy core's live reorder-buffer owner and dependency
signals. A fetched load read the wrong predicted value, then validated
against the coherent true value. Its completed younger window contained
both a direct and transitive dependency, plus an independent integer chain.

The passive planner marked three instructions for replay (the load and two
dependents) and three for retention, including the two independently
computed instructions. The checker matched those masks against the fetched
instruction PCs and compared 272 actual retirement records with the
independent interpreter. The copied fixture's `branches` count is a count
of plan observations here, not branch recovery evidence. Its earlier
coverage bin inventory is not reused as a claim of coverage for this test.

Importantly, neither mask drives the CPU. The actual execution took the
ordinary inclusive restart. This validates real dependency observation
with a settled younger integer window; it does not certify a production
drain signal, retain physical results across restart, or selectively
reissue instructions.

[Receipt](receipt.json) binds the actual RTL, planner, binary, and cases.
Run `verify-live-plan.py` on these files to check the existing logs. Use
`reproduce-live-plan.sh OUTPUT_DIR` to rebuild only this test.
