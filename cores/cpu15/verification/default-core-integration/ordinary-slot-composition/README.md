# CPU15 ordinary service to the reserved adapter slot

The exact service and adapter update their ordinary owner on the same
admission and corresponding terminal edges. Starting jointly empty, the
occupancy projection is inductive throughout the operating interval.
Other slots cannot duplicate the full ordinary owner: that owner uses
domain all ones and legitimate exploration uses a domain with its
upper two bits clear.

An ordinary request offered continuously while no ordinary owner is
live wins the reserved slot in at most two enabled edges. The one
possible first-edge loss is to eligible exploration fetch, which
turns preference back to ordinary service. A matching return can be
consumed in ordinary BUS_WAIT or unfenced page-walk WAIT_RSP.

Composed conservatively with the separately checked 3R+2 external-ready
send bound and a provider promise to present the matching response
within D cycles, an already offered service transaction terminates
within 3R+D+5 cycles in the stated operating envelope. This allowance
includes one local observation edge after at most two admission edges.
It requires stable operating reset/quiet/epoch conditions, no flush
blocking a walk result, and the matching receiver in its wait state.
It is not a guarantee for reset release, serial-preempted upstream
queues, permanent hardware or provider backpressure, or fresh tag
recycling.

    python3 check.py /path/to/exact-candidate /path/to/z3 /path/to/output
