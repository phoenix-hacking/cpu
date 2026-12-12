# CPU15 combined selective reissue and warm reset

Both fixtures elaborate the same named six-wide verification core, which
includes the selective-reissue backend and the one-bit warm-epoch guard.
Two reissue seeds check actual dependent reissues, corrected operand
recapture, and no repeated issue for retained independent work. Two warm
reset seeds exercise matching and wrong-value prediction across two epochs.
The wrong-value profiles check immediate inclusive fallback during warm
drain, with no selective wait or issue. The final warm reset drains live
owners and holds local reset without reusing the exhausted epoch. The four
runs check 484 retirement records. These are separate fixtures for the
same core variant, not one continuous workload or a default-core change.

```sh
bash cores/cpu15/verification/combined-recovery/reproduce.sh /tmp/cpu15-combined
```
