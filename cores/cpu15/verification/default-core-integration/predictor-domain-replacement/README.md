# CPU15 functional predictor tag and replacement isolation

At an arbitrarily colliding selected slot, a prediction requires the
full PC and domain. A different domain cannot read the stored value.
An accepted replacement starts confidence at zero and installs only
the new training value and tag. Lack of a committed, value-valid and
order-valid observation cannot install history.

The source projection covers exact tag and data semantics. It does
not claim timing isolation, independent table occupancy, every
caller or full context-switch behavior. The controls confirm that
the tag check matters and different domains can still replace a slot.

    python3 check.py /path/to/candidate /path/to/z3 /path/to/output
