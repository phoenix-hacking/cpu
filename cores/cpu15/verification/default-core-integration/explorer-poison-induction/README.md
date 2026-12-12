# CPU15 explorer poison recurrence and side effects

A used operand is poisoned if invalid, owned by a different
transaction, already poisoned, or colliding with a current allocation.
Poison propagates through an accepted owned write, so the same step
applies at each link of an uninterrupted dependency chain. An unused
operand does not poison an independent operation; legitimate
reallocation can intentionally replace the local data and history.

The actual engine blocks branch redirects on map poison, and blocks a
physical prefetch offer on captured address poison. Six exclusions and
four positive or removed-gate controls bound this source projection.
This is not full arbitrary transport/reset or RTL equivalence.

    python3 check.py /path/to/candidate /path/to/z3 /path/to/output
