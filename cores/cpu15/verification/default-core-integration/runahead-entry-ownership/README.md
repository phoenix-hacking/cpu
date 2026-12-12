# CPU15 first ENTRY physical ownership

On the actual accepted entry edge, the runahead candidate predicate requires
the ordinary translated read to be in the sent transport slot and rejects
a matched ordinary response on that edge. Using the verified operating
cycle adapter/epoch-guard coupling, this means an ordinary physical owner
still exists at the start of the first ENTRY-state cycle. A simultaneous
warm reset from NORMAL prevents that entry handshake.

The source-checked projection does not exclude the original response
draining later during ENTRY. It also has a satisfiable schedule abstraction
for a physical return on an accepted checkpoint-ack edge, before the
registered trigger notification reaches the first EXPLORE cycle. These
two schedules require independent RTL evidence before claiming reachable
full-core no-owner products. The scope assumes no global epoch change
during the entry transition and does not count any other physical owners.

    python3 check.py /path/to/exact-candidate /path/to/z3 /path/to/output
