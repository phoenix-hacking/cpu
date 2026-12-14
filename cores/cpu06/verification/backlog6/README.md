# CPU6 external integration and original graduation gate

The graduation qualifier retains the complete original CPU06-G007 contract.
Every V001–V012 scenario and every other G001–G009 gate is a prerequisite. It
does not rewrite any earlier evidence, change the production RTL, weaken the
original scope, or infer an OS result from the teaching firmware.

The immutable `../backlog5/formal-results.json` archive continues to supply the
CPU06-G008 proof. It compiles the actual two-entry private caches and MSI fabric,
with arbitrary read/write data and byte masks. Its permission/data theorem and
strict rank at most 160 apply under the stated unique-response and bounded
endpoint-service assumptions. The proof archive and its historical inputs are
not changed by this campaign. Production atomics, aliases, DMA boundaries,
quiescing and reset retain their separate executed simulation evidence.

The earlier prerequisite archives retain the inherited per-hart architectural
checks, stable and transient coherence coverage, protocol assertion negatives,
real encoded ordering programs, pending-walk interface tests, software-driven
remote SFENCE.VMA/FENCE.I synchronization, resource pressure, and reproduced
failure/repair cases. `qualification.json` fingerprints their exact requirement
rows and evidence. The aggregate publication gate independently replays their
validators in the original source views. Reused interaction counts are not
reported as new simulation executions.

## External Linux qualification

`boot/` is created only after the real CPU6 RTL runs OpenSBI 1.6 and Linux
6.12.60 through the `/init` userspace workload. The unchanged platform sources
are in `../backlog5-boot/`. The external image is built from pinned source archive
hashes by `verification/backlog6/boot/build-guest.sh`; the committed sources
include its kernel fragment, board description, platform code and assembly
userspace program. The C++ driver supplies clock/reset and simulator save/restore
only. CPU instructions, privilege, translation, caches, coherence, timers and
interrupt routing execute in SystemVerilog.

The explicitly selected `verification/backlog6/boot/guest2` profile uses upstream
Kconfig options: `EXPERT=y`, `SYSFS=n`, `PROC_FS=n`,
`CRYPTO_MANAGER_DISABLE_TESTS=y`, 100 Hz timer ticks and 16 MiB of kernel-managed
RAM. It retains MMU/Sv39, SBI, SMP with two harts, ELF loading and the built-in
initramfs. These settings reduce kernel initialization work in RTL simulation;
the exact userspace workload is byte-identical to the original profile. The
archive requires the actual resulting configuration, including the disabled
options, rather than trusting a requested fragment. No kernel source patch is
used. The original larger guest profile remains unchanged.

The retained host optimization record compiles byte-identical Verilator-generated
C++ at `-O3`. It records the original Verilator build, generated-file hashes
before and after, host compiler identity, exact make command and complete compiler
output. Assertions, observers, guest inputs and the production RTL remain in the
model. The complete qualified run starts cold with one optimized binary; it does
not splice runs from different executables.

The userspace parent pins itself to hart 0 and checks `getcpu`. A cloned process
with shared memory and a separate stack pins itself to hart 1 and checks
`getcpu`. Both execute 512 atomic increments, and the parent requires the
published completion flag and the shared total of 1024 before emitting the
success marker. Independently, the bench requires the Linux banner, `/init`
entry, more than 1000 S-mode and U-mode retirements on each hart, and Sv39 in both
modes. A firmware handoff, kernel banner, secondary startup, checkpoint or
watchdog by itself cannot pass this gate.

Long runs are divided into contiguous simulator checkpoints. Each intermediate
segment must end at its exact cycle boundary with exit 75, its saved SHA-256
must match the next resume input, and every segment must use the same image,
DTB, simulator binary and source build. There is exactly one cold `BOOT_INPUTS`
record. The final segment must finish normally with the ordered kernel,
userspace and per-hart observations. Complete individual outputs, their exact
concatenation, commands and hashes are retained. Checkpoint files and generated
simulators remain transient build outputs.

A separate cold execution corrupts only the DTB magic byte and must fail at
`BOOT_DTB_MAGIC` before the first retirement or kernel banner. The archive
checker additionally rejects missing kernel/init/workload markers, absent
per-hart execution, broken checkpoint chains, stale sources, altered inputs,
incomplete or reordered logs, wrong exit status, and appended failures. This
input negative is distinct from the protocol checker negatives in G003/G008.
The checkpointed positive run does not claim to exercise the optional terminal
negative flag, which is initialized before checkpoint restoration.

### Recorded execution

The completed run reached the checked SMP userspace result at **117,213,573
cycles**, after four 25-million-cycle save/resume boundaries and normal exit
from the fifth segment. All five segments used the same optimized simulator,
firmware image, DTB and guest profile. The raw Linux console includes secondary
startup (`2 CPUs`), `/init` entry and `CPU_BOOT_SMP_SHARED_OK`.

| Independent retirement observation | Hart 0 | Hart 1 |
|---|---:|---:|
| Total retirement events | 4,855,563 | 1,514,550 |
| Supervisor-mode events | 4,532,458 | 1,410,249 |
| User-mode events | 1,599 | 1,573 |
| Traps | 408 | 314 |

The portable boot checker validates 16 integration obligations and rejects 44
damaged records, console/configuration variants and the interrupted-UART
regression. The separately executed malformed-DTB control fails only at
`BOOT_DTB_MAGIC`. The original larger-profile run was stopped incomplete; none
of its partial progress contributes to these passing observations.

## Reproduction and validation

Build the guest and source-bound simulator with the unchanged helpers:

```sh
bash verification/backlog6/boot/build-guest.sh 2 ARCHIVES SOURCES GUEST
python3 tools/cpu05-10-backlog5-boot.py build --cpu 6 --output BUILD --verilator VERILATOR
python3 tools/cpu05-10-backlog6-boot.py run --cpu 6 --execution RUN --guest GUEST \
  --binary BUILD/sim/boot --build-record BUILD/build.json \
  --guest-profile verification/backlog6/boot/guest2
python3 tools/cpu05-10-backlog6-boot.py negative --cpu 6 --execution RUN --guest GUEST
python3 tools/cpu05-10-backlog6-boot.py archive --cpu 6 --execution RUN --guest GUEST \
  --guest-build-log GUEST_BUILD_LOG
python3 tools/cpu05-10-backlog6-boot.py check --cpu 6
python3 tools/cpu05-10-backlog6-boot.py self-test --cpu 6
python3 tools/cpu06-backlog6.py record
# The publication owner registers the exact proposed G009 and G007 rows.
python3 tools/cpu06-backlog6.py check
python3 tools/cpu06-backlog6.py self-test
```

The OS result is external integration evidence, reported separately from the
coherence/order campaigns and reduced formal theorem. Neither the OS run nor
this aggregate gate claims a general weak-memory proof, coherent DMA,
unbounded-environment progress, timing closure, CDC/RDC or physical signoff.
