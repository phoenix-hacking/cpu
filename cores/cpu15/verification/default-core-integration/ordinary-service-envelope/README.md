# Conditional CPU15 ordinary-service latency

The three exact-source premises are the reserved ordinary-slot
admission and transport bound, the stable-epoch Sv39 walk rank, and
the service arbiter's three eligible opportunities. A fetch can
perform up to three page-table reads and one final memory read. A
translation or already-translated data operation is no longer.

For ready intervals bounded by R and a matched provider return in D,
use H = 3R + D + 5 for one offered physical transaction. Conservatively
B = 4H + 6 bounds one ordinary service window, including local handoff.
From an already eligible service request the resulting bounds are
3B to admission, 4B to response presentation, and 4B + Q if the client
then consumes it within Q cycles.

These are explicit assumptions, not unconditional fabric or software
guarantees. The measurement interval must stay operating, unfenced and
unquiesced, with the normal single walker starting ready, no serial
preemption, and the offered class's response buffer clear while
waiting. Provider and endpoint timing remain external. The arithmetic
does not replace independent native results or prove all queues,
recovery arrangements, resets or the complete stage.

    python3 check.py /path/to/exact-candidate /path/to/z3 /path/to/output /path/to/default-core-integration
