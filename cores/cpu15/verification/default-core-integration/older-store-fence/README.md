# CPU15 delayed older store, precise FENCE and trained younger load

The actual release candidate receives a real bounded coherent store
response held for 32 cycles. The independent ROB monitor confirms that
the store remains its live head, no value speculation is admitted, and
the store retires only after that response. The following architectural
FENCE retires before the trained younger load is allowed to predict.
Prediction-disabled controls preserve the entire ISA trace.

The particular FENCE schedule leaves no younger instance of that load
in the ROB while the store is held. This is not an example of a live
younger load bypassing an older write, or a universal proof of all
store, FENCE and replay orderings.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    PYTHONDONTWRITEBYTECODE=1 python3 verify.py .
