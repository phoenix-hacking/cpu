# CPU09-G009: external firmware and OS qualification

The existing [CPU9 boot archive](../../backlog7/boot/results.json) satisfies
G009 on the current standalone source selection. The requirement ledger had
not yet consumed its [proposed closure row](../../backlog7/boot/proposed-rows.json).
Its earlier statement that only the teaching firmware had executed is superseded
by this source-bound external OS evidence.

This change revalidates the archived execution; it does not rerun the simulator
or replace its original records. All 61 source and artifact bindings match the
current files, including every production source selected by `cores/cpu09/rtl.f`,
the boot platform, the SystemVerilog observers, the clock-only host driver,
configured guest inputs, and retained logs. The original build and simulator
binary identity remain recorded in the archive.

## Executed behavior

The archived run cold-boots the actual two-hart CPU9 RTL through OpenSBI 1.6
and Linux 6.12.60. Five contiguous simulator segments form one unbroken
checkpoint chain, with a cold reset only in the first segment. At cycle
102,806,074, the independently checked userspace workload reports
`CPU_BOOT_SMP_SHARED_OK` and the simulator exits normally.

| Observed retirement events | Hart 0 | Hart 1 |
|---|---:|---:|
| Total | 5,026,216 | 1,233,763 |
| Supervisor | 4,673,189 | 1,147,303 |
| User | 39,831 | 1,561 |
| Traps | 377 | 265 |

The 16 required cells include kernel/init entry, per-hart supervisor and user
execution under Sv39, secondary-hart startup, checked CPU affinity and `getcpu`,
and the shared atomic sum of 1,024. A separate malformed-DTB execution of the
same simulator is rejected at `BOOT_DTB_MAGIC` before guest execution.

The result already exceeds the user's accepted kernel-only scope. The original
G009 interaction requiring checked userspace and secondary-hart synchronization
can therefore remain unchanged.

## Revalidation

Run from the repository root:

```sh
python3 tools/cpu08-10-backlog7-boot.py check --cpu 9
python3 tools/cpu08-10-backlog7-boot.py self-test --cpu 9
```

The first command checks the source selection, exact guest and upstream
identities, compiler inputs, checkpoint sequence, raw console concatenation,
retirement observations, required cells, and original negative execution.
The second command rejects all 44 damaged-evidence controls, including missing
kernel/workload observations, broken checkpoint chains, changed inputs, and
invalid configurations. The unmodified archive passes before the damaged
variants are challenged.

The [revalidation receipt](revalidation.json) records the reviewed commit,
archive digest, exact commands, and log digests. The logs are
[check.log](check.log) and [self-test.log](self-test.log).

This closes the finite external firmware/OS requirement. It does not establish
formal correctness, exhaustive ISA behavior, unrestricted Linux compatibility,
or physical implementation sign-off. G007 and G008 have their own evidence.
