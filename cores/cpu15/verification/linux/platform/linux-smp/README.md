# CPU15 Linux SMP: early kernel entry

On the actual two-hart CPU15 model qualified by the [OpenSBI HSM test](../epoch/README.md),
hart 1 entered the pinned Linux 6.12.60 kernel in supervisor mode. At two consecutive saved
boundaries its last retired PC was physical `0x80201100`, which maps to the Linux early
BSS-clear loop in the exact linked image. Its supervisor retirement count grew from
40,448 to 61,280 while the reported trap count was unchanged. Hart 0 was still in
firmware. Both snapshots show zero userspace retirements and neither a kernel console
banner nor init. This is a handoff checkpoint, **not a Linux SMP or userspace pass**.

The read-only inspector was linked against the same generated Verilated model and
restored each exact-input checkpoint in a separate process without evaluating any
additional cycles. [Observed counters](entry-observations.log),
[linked instruction bytes](entry-symbols.txt), and the [receipt](entry-receipt.json)
specify the scope. The seeded DTB and RAM checkpoint are deliberately not published.
The build identity commits to those input bytes without publishing raw data. The
[checkpoint monitor](../checkpoint/cpu15_boot_linux_smp_tb.sv) separately requires
kernel and init messages, Sv39 userspace retirement on both harts, and the
[u-mode program](smp-init.S)'s affinity and shared-counter result for a full SMP pass.

## Supervisor virtual memory

The same boot-hart execution advanced to the linked kernel's high virtual
addresses. Across two later checkpoints, that hart was in supervisor mode
with the actual registered `satp.MODE` set to 8 (Sv39) and its supervisor
retirement count increased by 18,410. The other hart was still in machine
mode. The read-only observer decodes only the mode and privilege bits from
the saved architectural CSR, not the page-table address or any guest memory.
[Observations](vm-observations.log), [resolved kernel symbols](vm-symbols.txt),
and the [Sv39 receipt](vm-receipt.json) bind this result to the original
kernel-entry run. It does not qualify userspace or secondary-hart boot.
