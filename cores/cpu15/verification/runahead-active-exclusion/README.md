# CPU15 active prediction/runahead exclusion

The source-linked Boolean induction projection checks reset, admission, active
execution, and retirement gates for both the original policy RTL and the
release candidate. An existing ordinary value-prediction cohort blocks
runahead entry. The accepted entry edge and active runahead controller both
mask fresh value prediction, including that very first edge. Normal
architectural retirement is blocked under the same barrier.

Removing either admission guard makes an overlap satisfiable in the model.
A held physical transport response while runahead is active also remains
satisfiable: the proof deliberately does not eliminate those obligations or
late responses after architectural restoration. The active-state result is
conditional on the source-matched transition projection, not whole-core
sequential RTL equivalence, and CPU15-V004/V008 still need qualification for
other reachable interactions.

To recreate a receipt, pass the four exact module files from the indicated
baseline or candidate checkout to `check.py --core ... --backend ...
--predictor ... --controller ... --solver z3 --out ...`.
