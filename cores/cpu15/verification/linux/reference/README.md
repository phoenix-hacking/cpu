# Matched-board Linux bring-up on the CPU5 reference RTL

This isolates the guest and firmware before attempting the separate CPU15 SMP
platform. The previous optional CPU5 experiment used another board's embedded
UARTLite device tree. This run uses the exact in-tree CPU5 DTB, native byte
8250 console, and a new RV64 payload. It does not use the old external image and
does not rerun or change any released regression.

ROM supplies the original DTB at `0x87f00000`. OpenSBI's generic platform
relocates it to `0x82200000` for supervisor-mode entry; the executable payload
starts at `0x80200000`. The small SBI test checks the hart ID, relocated FDT
magic, and bare `satp`, calls SBI BASE and TIME, then checks that the
supervisor handler takes interrupt cause 5 before printing the success marker.
The Linux test boots a separate payload with a built-in minimal initramfs. Its
pass requires an actual `uname` system call from `/init`, a checked Linux
response on UART, over 1,000 retired U-mode events, and active Sv39.

## Rebuild and run

Use GCC 14.2.0 and Binutils 2.44 targeting RV64 Linux, native GCC/C++, Verilator
5.054, GNU make, Python 3, flex, bison, m4 and bc. Fetch the two archives into a
separate directory. The launcher checks their recorded SHA-256 hashes and the
committed DTB; it never installs packages or changes archived source files.

- `opensbi-v1.6.tar.gz`: [OpenSBI tag archive](https://codeload.github.com/riscv-software-src/opensbi/tar.gz/refs/tags/v1.6).
- `linux-6.12.60.tar.xz`: [kernel.org release archive](https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.12.60.tar.xz).

From the repository root:

```sh
bash cores/cpu15/verification/linux/reference/build-and-run.sh sbi /path/to/downloads /path/to/build
MAX_CYCLES=160000000 bash cores/cpu15/verification/linux/reference/build-and-run.sh linux /path/to/downloads /path/to/build
```

The SBI mode uses only the FDT-backed UART, CLINT-compatible IPI and timer, and
PLIC drivers. Linux mode uses the upstream generic configuration. A watchdog,
firmware banner, kernel banner, or diagnostic trace alone is not a pass.
See [CPU15 platform plan](../PLATFORM_PLAN.md) for the separate two-hart test.

## First bounded reference result

The first observed kernel run reached real S-mode execution on the CPU5 RTL,
printed Linux 6.12.60 over the board UART, and entered the high-half virtual
kernel. It expired at 80 million cycles after 7,884,704 retired events, with
no userspace. See the [result record](cpu05-linux-80m.json) and
[UART and retirement log](cpu05-linux-80m.log). This is evidence of a kernel
handoff, not a successful userspace boot or a CPU15 graduation result.

The separate SBI reference smoke completed its supervisor timer check in
38,883,065 cycles. See the [record](cpu05-sbi-timer.json) and
[log](cpu05-sbi-timer.log). It verified SBI timer delivery on one CPU5 hart,
not on the CPU15 shell.

## Reference kernel interrupt and console handover

An independent 190-million-cycle run uses the simulator-oriented kernel fragment
and injects fresh entropy through `/chosen/rng-seed`. It confirms the Linux
random subsystem initialized, the PLIC driver mapped 31 sources, and the 8250
driver took over the UART console. The watchdog fired after 18,394,070 retired
events, with no userspace retirement. This is a bounded **CPU5 reference board**
driver result, not a Linux userspace pass or CPU15 hardware sign-off.

With `fdtput` installed, reproduce the profile using the same archives and tools:

```sh
MAX_CYCLES=190000000 bash cores/cpu15/verification/linux/reference/build-and-run.sh   linux-entropy /path/to/downloads /path/to/build
```

The launcher still returns a failure if the full userspace check does not pass.
See the [receipt](cpu05-linux-190m.json) and [log](cpu05-linux-190m.log).
The random seed and the generated seed-bearing DTB are not published.
