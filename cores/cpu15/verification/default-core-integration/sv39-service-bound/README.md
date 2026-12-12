# CPU15 ordinary Sv39 walk under a finite memory envelope

The exact CPU15 candidate uses the inherited Sv39 walker for ordinary
translation. A miss begins at level two. The source-pinned projection
assigns a rank to send/wait pairs; each accepted send and matched
response lowers it, and a legal nonleaf moves down one level. At level
zero even a nonleaf terminates with a fault. The stable-epoch walk
therefore has at most three PTE reads. Hits, bare mode and early faults
are shorter; a PMP fault can terminate without sending.

If every entered level resolves within T cycles, including send and
matched return or a local denial, the walk is observed complete within
3T + 2 cycles of an accepted stable-epoch translation; the additive
slack covers local handoff. This is conditional: no reset, SFENCE or
epoch restart, finite provider and adapter latency, and a consuming
service. A stale response can reset the rank and an absent response can
stall it. This does not bound provider latency, arbitrarily repeated
flushes, or the time to present an ordinary arbitration opportunity.

    python3 check.py /path/to/exact-candidate /path/to/z3 /path/to/output
