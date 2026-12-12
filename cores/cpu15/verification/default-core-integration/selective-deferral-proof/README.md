# Selective replay deferral bound

This source-bound projection checks the exact candidate's three-bit deferral counter, selective fire/wait predicates and entry to the inclusive replay fallback branch. If eligibility remains asserted, the correct root result is unavailable, and replay remains live without a competing flush, the core waits at most four cycles before taking that fallback branch rather than waiting for the root indefinitely. A ready root can still fire without waiting. Interrupts, active runahead, stopped admission, ordinary result prediction and the other gated configurations cannot use the selective wait.

The proof includes reset establishment and one-step invariance for every in-bound counter value. Six forbidden cases and the conditional ready-root case are unsatisfiable; ordinary nondeferred fallback and a timeout-removed control are satisfiable. This checks the initial fallback branch before later branch-candidate priority, not complete architectural recovery or a bound on external memory.

To reproduce, pass the pinned branch's backend and core SystemVerilog paths, the Z3 executable and an output directory to `python3 check.py`. The script requires exact guard and counter source forms and records the input source hashes.
