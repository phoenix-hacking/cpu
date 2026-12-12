# CPU15 queued ordinary service: bounded arbitration opportunities

The exact release candidate's ordinary service rotates across fetch,
translation and data. When it is idle and not taking a serial request,
a class qualifies only while its request is valid and its own response
buffer is clear. A continuously eligible class wins no later than the
third such idle opportunity, even if both competitors keep requesting.
Each loss decreases its circular distance to service; the third
opportunity is demonstrably needed with all three competitors.

Z3 checked five exclusions and four satisfiable controls. A frozen
rotation can starve demand, serial work can preempt an otherwise
eligible demand, and an occupied response buffer can block that class.

This is a source-pinned induction projection of the arbiter, not a
whole-core unbounded equivalence result. Given at most U cycles to the
first eligible opportunity and at most B between eligible opportunities,
the admission wait is at most U + 2B. Neither U nor B follows from this
proof: MMU progress, downstream response acceptance, provider return
bounds and serial preemption remain separate. The previously checked
adapter send bound begins after adapter admission, not here.

    python3 check.py /path/to/exact-candidate /path/to/z3 /path/to/output
