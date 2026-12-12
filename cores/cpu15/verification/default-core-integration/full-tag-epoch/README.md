# CPU15 full external tag epoch and certified reuse

The actual release transport guard allocates every one of the 65,536
numeric tags. The independent checker observes unique IDs, 65,533
same-edge replies, three delayed replies returned out of order, one
stale duplicate consumed without relaying it to the core, and no
reuse before the provider's explicit certification.

The first new-epoch request was already waiting locally. It cannot
leave during acknowledged recycle hold. Afterwards tag zero belongs
to its fresh local owner, even when the reply is backpressured, and
the pending warm reset completes only after all work drains. Removing
the actual hold from request-valid fails the exact ACK hold checker.

This exercises the exact guard and its real full-width counter, not
full-core interaction with arbitrary providers. Certification represents
the provider's guarantee that no old response can arrive after reuse.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    python3 verify.py .
