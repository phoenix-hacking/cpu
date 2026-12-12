# CPU15 runahead data and instruction byte window

The exact explorer bounds transient traffic to its declared ordinary
RAM window. Its enabled byte mask is exactly the contiguous encoded
size. All eight bytes of a physical aligned fetch or prefetch word
remain in that window, and poisoned data addresses cannot offer a
prefetch. Local stores use the every-enabled-byte check, not just
base-address classification. A start-only implementation would
accept some accesses that cross the upper boundary.

This source-bound bit-vector proof checks the engine address cone.
It is not a claim of full platform PMP, virtual translation, or
external device isolation across all modes.

    python3 check.py /path/to/exact-candidate /path/to/z3 /path/to/output
