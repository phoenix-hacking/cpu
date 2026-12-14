# Minimal two-hart external OS profile

This profile runs unpatched **OpenSBI 1.6** and **Linux 6.12.60** on the actual
CPU6 or CPU7 SystemVerilog platform. It qualifies the original G009 requirement:
the configured kernel reaches an ELF userspace program, starts both harts, and
performs checked synchronization between them. It is a small initramfs workload,
not a general-purpose distribution or a claim that every Linux configuration
has been tested.

The userspace [init.S](guest2/init.S), device tree and OpenSBI platform source
are copied unchanged from the earlier two-hart profile. The test creates a
second process sharing its address space, assigns the processes to different
harts with `sched_setaffinity`, checks each assignment with `getcpu`, and makes
each process perform 512 `amoadd.w.aqrl` operations on a shared counter. The
parent checks the release/acquire completion protocol and the exact total
of **1,024** before printing the success marker. A rejected syscall, wrong hart
or wrong shared result prints the failure marker.

The independent SystemVerilog observer requires more than 1,000 user and
supervisor retirements on **each** hart, Sv39 in both modes, ordered retirement,
precise trap side effects, the ordered kernel/init/workload markers and normal
simulator completion. A cold malformed-DTB run must fail at the named magic
checker. Checkpoints contain the actual simulator state; the archive gate
requires a single cold reset and an unbroken sequence of checkpoint identities
and cycle counts.

## Explicit kernel configuration

The [configuration fragment](guest2/linux.fragment) retains MMU, SBI, SMP with
two harts, ELF loading, initramfs, timer/PLIC interrupts and serial console.
It uses a 16 MiB kernel memory limit and a 100 Hz scheduler tick. The physical
testbench memory and device map remain unchanged.

`CONFIG_EXPERT=y` exposes the upstream options used to omit `/proc` and sysfs.
`CONFIG_CRYPTO=y` with `CONFIG_CRYPTO_MANAGER_DISABLE_TESTS=y` omits the kernel's
optional cryptographic library startup self-tests. The normal kernel random
number implementation remains present and receives fresh build-time entropy
in the DTB. These choices reduce unrelated startup work in the OS integration
fixture; the CPU's architectural, arithmetic, coherence and formal verification
campaigns remain separate prerequisites with their existing coverage.

The earlier 48 MiB profile and its evidence remain under
[`verification/backlog5/boot`](../../backlog5/boot). CPU5's already-completed
external boot is revalidated using that earlier profile. Only CPU6 and CPU7
use this new profile.

## Build and execute

Use a RISC-V Linux cross compiler, GNU make, device-tree compiler and the usual
Linux/OpenSBI host build dependencies. The build script checks the pinned
upstream archive SHA-256 values before using them. Build outputs and the
entropy-bearing DTB stay outside the repository.

```sh
JOBS=4 bash verification/backlog6/boot/build-guest.sh 2 \
  /path/to/upstream-archives /path/to/upstream-sources /path/to/guest-build

python3 tools/cpu05-10-backlog5-boot.py build --cpu 6 \
  --output /path/to/cpu6-build --verilator /path/to/verilator
python3 tools/cpu05-10-backlog6-boot.py --help
```

The checkpoint runner records the selected profile, guest and simulator
identities and every segment command. The per-stage archived build records
document any generated-C++ optimization, with original generated-source
fingerprints and the exact compiler recipe. No RTL assertions or architectural
observers are disabled by that optimization.

## Upstream inputs

- [Linux 6.12.60 source archive](https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.12.60.tar.xz)
- [OpenSBI v1.6](https://github.com/riscv-software-src/opensbi/tree/v1.6)

The retained configuration, guest sources, build logs, image digests, console
logs, per-hart observations and damaged-evidence controls define the qualified
scope. The external boot does not replace the separate memory-order or
coherence proofs.
