# Zero-owner DRAIN warm reset after a genuine trigger-driven exit

The coherent root returns on accepted checkpoint acknowledgement.
Registered notification then terminates the first EXPLORE cycle.
The test enters real DRAIN with no accepted physical, adapter or
exploratory request remaining and no pseudo instruction executed. It
asserts warm reset and an eligible timer in that exact DRAIN cycle.

The actual architectural checkpoint must restore before local reset,
memory remains committed, the stale old response is rejected while a
fresh request is live, and the held timer is taken precisely once
after software rearms. The independent ISA checker observes true
retirements only. This directed schedule is not a universal reset claim.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    PYTHONDONTWRITEBYTECODE=1 python3 verify.py .
