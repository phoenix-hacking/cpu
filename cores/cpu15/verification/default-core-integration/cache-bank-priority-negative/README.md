# CPU15 full-core same-bank refill priority checker control

The previous native exact-candidate cases showed an ordinary refill
and a version-matching speculative fill reaching the same data bank
together. The ordinary refill won and the speculative fill was
rejected.

This separate six-wide build removes the actual speculative-fill bank
priority gate, without editing the independent checker. The two
runahead-disabled controls pass, then the actual speculative fill is
incorrectly accepted and the checker rejects the exact bank exposure.
Healthy four/six-width evidence is reused, not rerun.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    PYTHONDONTWRITEBYTECODE=1 python3 verify.py recorded
