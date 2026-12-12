# Default-integration candidate Linux kernel entry

The separate candidate simulator was built from the exact four-file
verification-branch commit. It cold-booted with the same pinned firmware,
Linux 6.12.60 and DTB bytes as the original run, but with a different binary
identity and checkpoint namespace. No baseline state was restored.

At 2.75 and 3.0 million cycles, hart 1's last physical PC was
`0x80201100`, the linked kernel's early BSS-clear loop. Its real supervisor
retirement count rose from 19,616 to 40,448. Hart 0 was still in firmware;
no user-mode instructions, init result, or dual-hart Linux pass were
observed. This is a candidate-specific early handoff only.

The receipt binds the exact candidate and payload identities and the
read-only summaries. Guest RAM and the seed-bearing DTB are not included.
