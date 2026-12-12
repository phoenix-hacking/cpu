# CPU15 adapter ready through the external epoch guard

This source-checked projection composes two earlier results: equal
adapter/guard geometry and the proved per-local-ID sent/owner coupling,
plus the adapter's bounded normal-request arbitration.

For one, two, and four exploration slots, an unsent held adapter request
implies a spare external guard slot. Thus a provider ready window is
also an adapter ready window while the guard is out of quiet, reset,
tag exhaustion, and recycle hold. The previously established
3R + 2 normal-request send bound applies under an external ready
interval R with those gates open. For the serial service already in
its ordinary BUS_WAIT state, its matching response input is ready;
that cone cannot itself backpressure the return.

The proof does not bound provider return scheduling, queued upstream
service selection, MMU response stalls, reset-release sequencing or
recycling. Blocking by recycling is a satisfiable control. Destroying
the prior owner coupling makes full-guard blocking satisfiable. This
is not a statement of full-stage graduation.

    python3 check.py /path/to/exact-candidate /path/to/z3 /path/to/output
