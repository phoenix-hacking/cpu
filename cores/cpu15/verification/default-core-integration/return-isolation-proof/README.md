# CPU15 runahead return routing during cancellation

For the exact CPU15 candidate, the runahead engine and its adapter share the same reset signal. Engine response-ready depends on that reset signal, not on exploration activity. This source-bound projection checks that a matched engine response can always drain while the shared local reset is released, even after cancellation. A killed response cannot fill the cache. The ordinary return preserves its separate readiness and cannot also be delivered to the engine.

The solver covers the 1-, 2-, and 4-exploration-slot configurations in the projected routing. Six forbidden relations are unsatisfiable; three cover/negative cases are satisfiable, including a witness that incorrectly gating the engine's ready with activity would block a canceled return. Ordinary backpressure remains real.

This projection assumes a valid matched owner or its same-edge send. It does not prove global provider fairness, bounded ordinary-service readiness, or full recovery/ownership across reset. It supplies a return-side condition to pair with the separate [ordinary send bound](../../policy-adapter-service-bound/README.md).

Reproduce with `python3 check.py /path/to/pinned-candidate /path/to/z3 /path/to/output`. The script checks the exact signal connections and predicates before solving the projection and records source digests.
