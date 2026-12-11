# Resumable CPU15 board simulation

The host driver steps the actual CPU15 epoch boot board and saves the
Verilated model and context at a completed falling edge. A resume must use
the same simulator executable, payload and DTB under an unchanged SHA-256
identity, with its previous cycle count. A segment save returns exit 75;
that result is not a guest pass.

The checked copy workload was run uninterrupted and then with save at
100,000 and restore in a fresh process. Both runs finished at simulated
cycle 131,297 with 17,007/10 architectural retirements. This qualifies
one board workload, not Linux. Raw checkpoints contain guest RAM and are
not part of the evidence.

Reproduce from the repository root with the same toolchain as the epoch test:

    bash cores/cpu15/verification/linux/platform/checkpoint/reproduce-copy.sh /path/to/output
