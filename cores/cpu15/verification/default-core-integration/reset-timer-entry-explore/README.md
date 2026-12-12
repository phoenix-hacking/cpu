# CPU15 warm reset and machine timer at ENTRY and first EXPLORE

The exact policy release candidate enters runahead with a genuine ordinary
trigger response held by the coherent provider. This fixture asserts
warm reset and an eligible machine timer together in two different actual
controller states: ENTRY before checkpoint acknowledgment, and the first
EXPLORE interval before any pseudo instruction or exploratory request.

The independent checker verifies the true selected state, accepted
ordinary ownership, checkpoint preservation and restoration, and physical
drain before local reset. No exploratory request or pseudo instruction is
allowed in these two profiles. The original physical response is saved
and injected after restart against a fresh owner; its stale rejection
must leave the new owner intact. The timer remains asserted until one
precise trap occurs after architectural restart and software rearm,
then MRET must continue at the right instruction. All retirement and
committed memory are checked against the independent ISA and memory
models.

This is an early-state witness with an ordinary trigger outstanding.
It does not qualify arbitrary traffic, all zero-outstanding cases, or
full CPU15 architecture sign-off. Use exact candidate
6468285166334f80b05d4eead917baf05ac46f52, Verilator 5.054 and GCC 14.2.
The sibling generators supply source text only.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    python3 verify.py .
