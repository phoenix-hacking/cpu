# First EXPLORE warm reset after same-acknowledgement root drainage

A real coherent root memory response handshakes on the exact accepted
checkpoint acknowledgement edge in ENTRY. The next edge is the first
EXPLORE cycle, with registered trigger completion and no remaining
physical, adapter or exploratory owner. Warm reset and an eligible
machine timer now coincide at that edge.

The independent checkpoint, retirement and committed-memory checks are
preserved. The test also requires stale-response rejection and exactly
one precise timer trap/MRET after software rearms. This is a directed
V011 schedule, not full reset or CPU15 sign-off.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    PYTHONDONTWRITEBYTECODE=1 python3 verify.py .
