# CPU15 warm reset and minimum-tag reuse overlap

The actual two-hart CPU15 board accepted a real warm-reset request on hart 0
at the same edge as its certified reuse of the only available tag (cycle
590). Hart 0 drained, restarted exactly once, preserved its committed
signature, returned to the program, and verified hart 1's coherent reply.
Hart 1 did not reset.

The test saw 136 and 42 provider-certified reuse barriers, 306 and 430
retirement records, and zero stale responses. The positive completed at
cycle 2,949. The same model rejected a second binary with a deliberate
wrong expected signature at the exact data checker.

This verification-only wrapper exposes the existing warm-reset input on
the unchanged CPU15 policy core. It retains the real, unchanged board
epoch barrier. This qualifies one warm-request/recycle overlap in the
centralized compatibility profile at the minimum tag allocation limit.
It does not model arbitrary post-certification late responses, resets
under active speculation, DMA or Linux.

[Receipt](receipt.json) binds the previous audited RTL platform, the new
wrappers, startup workload and checked outputs. From the repository root:

    bash cores/cpu15/verification/linux/platform/epoch/warm-epoch/reproduce-warm-epoch.sh /path/to/output

The archived logs can be checked directly with `verify-warm-epoch.py`.
