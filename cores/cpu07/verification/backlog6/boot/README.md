# CPU07 external firmware and Linux qualification

This directory retains the external integration evidence for `CPU07-G009`.
The checker accepts a result only after one cold boot of the actual CPU07 RTL
has executed OpenSBI, Linux, and the checked two-process userspace workload.
Firmware handoff, a Linux banner, a saved simulator state, and a watchdog exit
are insufficient to close the requirement.

## Checked result

The retained cold boot completed at **151,791,763 simulated cycles** across
seven contiguous execution segments. Linux brought both CPUs online, entered
`/init`, and emitted `CPU_BOOT_SMP_SHARED_OK` before normal simulator finish.
All 16 required integration cells are hit. The malformed-DTB runtime control
and 44 damaged-evidence/configuration controls also pass.

| Architectural observation | Hart 0 | Hart 1 |
|---|---:|---:|
| Total retirements | 5,581,163 | 832,224 |
| Supervisor retirements | 5,236,922 | 729,571 |
| User retirements | 3,275 | 1,562 |
| Trap observations | 489 | 340 |

The observer also saw supervisor and user Sv39 operation on both harts.
The explicit two-hart affinity check and shared atomic total qualify
`CPU07-G009`; the original CPU07 production RTL and earlier evidence remain
unchanged.

## Hardware and software configuration

The SystemVerilog board in `../../backlog5-boot/board.sv` instantiates the
production `cpu07_soc` with both harts, both issue lanes, branch prediction,
and gshare enabled. Each private L1 has 16 lines and the shared L2 has 256
lines. The normal CPU06 coherence fabric connects the harts to the external
timer, UART, PLIC, and memory responder. The memory responder preserves
transaction identity. Both harts reset to the ROM at `0x1000`; the ROM supplies
each hart's identity and the FDT address before entering OpenSBI at
`0x80000000`.

The guest profile is `verification/backlog6/boot/guest2`. It uses unpatched
OpenSBI 1.6 and Linux 6.12.60, with Sv39, the SBI interface, an ELF initramfs,
and two online CPUs. Linux is configured for 16 MiB of RAM and 100 Hz timer
ticks. Optional procfs, sysfs, and crypto library startup self-tests are
disabled in this explicitly retained profile. The complete kernel
configuration and guest build log accompany the result.

The initramfs `/init` first pins the parent process to hart 0 and verifies
`getcpu`. It creates a child with shared memory, pins that child to hart 1,
and independently verifies `getcpu` there. Each process performs 512 shared
atomic increments. A release/acquire synchronization sequence precedes the
parent's check that the final sum is 1024. Only that checked result emits
`CPU_BOOT_SMP_SHARED_OK`.

The RTL observer additionally requires more than 1,000 user and supervisor
retirements on each hart, Sv39 observations in both privilege modes on each
hart, ordered retirement, and precise trap side effects. Normal simulator
termination must follow the Linux banner, `/init` entry, and workload result
in order.

## Retained evidence

`results.json` binds the exact stage RTL, board, observer, clock-only driver,
guest sources, build receipts, raw segment logs, kernel configuration, and
archive checker. `console.log` is the exact concatenation of the segment
logs. The execution record requires a single cold reset followed by a
contiguous chain of checkpoint hashes and cycle counts. Checkpointing only
resumes the same simulator state; it supplies no architectural result.

When host C++ optimization is used, the build receipt records the original
Verilator build, the exact recompilation command, the unchanged generated
source hashes, the compiler version, and the resulting executable hash.
This changes simulation throughput without changing the CPU RTL, observer,
guest, or simulated clock sequence.

`negative-dtb.log` records a separate cold run in which the first DTB magic
byte is corrupted. The same simulator must stop at `BOOT_DTB_MAGIC` before
the first boot input marker. The archive checker also rejects damaged
completion, guest, per-hart, source, and checkpoint evidence.

## Reproduction

Use a RISC-V GNU Linux cross toolchain, `dtc`, `fdtput`, Make, a host C++
compiler, and Verilator with save/restore support. Place the pinned Linux and
OpenSBI source archives in an archive directory; `build-guest.sh` verifies
their SHA-256 values. The following commands build a fresh guest and a
source-bound simulator without requiring the host optimization used by a
retained run:

```sh
bash verification/backlog6/boot/build-guest.sh 2 \
  /path/to/archives /tmp/cpu7-sources /tmp/cpu7-guest \
  > /tmp/cpu7-guest-build.log 2>&1
python3 tools/cpu05-10-backlog5-boot.py build --cpu 7 \
  --output /tmp/cpu7-build --verilator verilator --jobs 2
python3 tools/cpu05-10-backlog6-boot.py run --cpu 7 \
  --execution /tmp/cpu7-boot --guest /tmp/cpu7-guest \
  --binary /tmp/cpu7-build/sim/boot \
  --build-record /tmp/cpu7-build/build.json \
  --guest-profile verification/backlog6/boot/guest2 \
  --cycles 1200000000 --segment-cycles 25000000
python3 tools/cpu05-10-backlog6-boot.py negative --cpu 7 \
  --execution /tmp/cpu7-boot --guest /tmp/cpu7-guest
python3 tools/cpu05-10-backlog6-boot.py archive --cpu 7 \
  --execution /tmp/cpu7-boot --guest /tmp/cpu7-guest \
  --guest-build-log /tmp/cpu7-guest-build.log
python3 tools/cpu05-10-backlog6-boot.py check --cpu 7
python3 tools/cpu05-10-backlog6-boot.py self-test --cpu 7
```

The build supplies fresh entropy in the DTB and records its exact hash;
reproduction therefore concerns the configured boot and checked behavior,
not a fixed entropy-bearing DTB. This qualification covers the retained
minimal Linux profile. General distributions, additional drivers, physical
timing, and broader ISA claims require their own evidence.
