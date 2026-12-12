# CPU15 temporary byte store: arbitrary masks and offsets

The source-bound projection follows one arbitrary observed load byte
and all eight store-byte updates at 64-bit addresses. An eligible byte
is exactly one of known-forwarded, poisoned or missing. The full word
tag and context are checked even when physical indices alias.
Non-evicted poisoned overwrites in any of the eight store lanes cannot
subsequently forward known data. This holds with one, two or four
temporary words and arbitrary byte masks and alignment.

The current load observes the old registered state, not a simultaneous
store. The SAT example shows a same-edge miss followed by a known byte
after the store is registered. Clear suppresses the current sample and
invalidates the next byte. Overflow on an enabled lane and a poisoned
store address are rejected.

This is a projected local proof, not whole-RTL equivalence or an
integrated all-interleavings store visibility claim.

    python3 check.py /path/to/exact-candidate /path/to/z3 /path/to/output
