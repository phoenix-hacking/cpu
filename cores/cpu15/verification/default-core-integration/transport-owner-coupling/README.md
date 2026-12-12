# CPU15 adapter and external epoch-guard ownership

This is a source-checked per-local-ID induction projection of the exact
policy candidate. The adapter marks its slot sent on the exact handshake
that allocates the guard's fresh external owner. The mapped ordinary or
exploration reply ends that adapter slot exactly on the guard's termination
handshake. A just-accepted reply drains both owners if the consumer accepts
it; if it is backpressured, both retain the owner. A previously allocated
external match takes priority over a possible fresh match. A physically
unmatched stale response cannot retire a current owner.

The SMT checks use exact RTL connections, finite local-slot range,
allocate-only-into-a-free-slot, valid sent-slot identity, and the old guard
lookup naming a real owner. Cold reset establishes empty maps. Operating
cycle induction is not a full verification of guard internals or asynchronous
reset-release transitions, provider guarantees, or tag re-use after an
external recycle barrier. Satisfiable controls exercise the actual
zero-latency and simultaneous-other-owner cases, and expose wrong mapping
and premature fresh-match models. No production RTL was changed.

    python3 check.py /path/to/exact-candidate /path/to/z3 /path/to/output
