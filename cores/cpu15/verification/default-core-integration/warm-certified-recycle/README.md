# CPU15 warm reset followed by certified external tag reuse

The exact release candidate runs the existing independent warm-reset
and held-timer oracle with a 64-tag namespace. It drains old physical
owners, restores the checkpoint, completes warm reset, and rejects a
genuine delayed duplicate while a new warm-epoch owner is live. That
duplicate is from the same provider tag namespace: it is injected
before certification, never after the provider declares all its prior
work extinct.

Later the real provider drains, certifies reuse, and holds its
acknowledgement before the new numeric tag zero is allowed. A precise
timer trap and MRET after rearm and all architectural retirements remain
checked at both widths and both seeds.

This is a finite warm-reset-then-recycle sequence, not a claim of
all simultaneous reset, recycle and speculative traffic orders.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    PYTHONDONTWRITEBYTECODE=1 python3 verify.py .
