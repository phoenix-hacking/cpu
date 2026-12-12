# CPU15 real load access fault during value prediction

The exact CPU15 release candidate trains a real load and executes its
dependent instruction with a predicted value. The coherent provider
returns a persistent data-access error rather than a mismatching
value. An independent architectural memory model receives the same
error contract only after the older setup write has retired.

With prediction enabled, CPU15 discards the outstanding predicted
owner, then retires one precise load access fault on the distinct fresh
owner with the exact expected instruction and fault address. Fault-free
preceding retirement/store history agrees with the prediction-disabled
fault control. The real provider emits one error for the disabled
control and two for the enabled case (original and fresh attempt).
Both widths and seeds are tested.

This does not include a simultaneous timer or all potential recovery
competitors.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    PYTHONDONTWRITEBYTECODE=1 python3 verify.py .
