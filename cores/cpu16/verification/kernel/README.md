# CPU16 V009 on Linux 6.12.60

This is a kernel-only test of CPU16 vector hardware on the four- and
six-wide hosts. A small [test workload](cpu16_probe.c) is linked into
Linux. The [installer](install.py) calls it inside `start_kernel` after
stack initialization. The guest stops there. There is no initramfs,
user-mode handoff, console login or application.

## Replay the observation trace

From the repository root, with the pinned Verilator installed, run

```sh
make kernel-replay CPU=16
make report CPU=16
```

The hosts produced identical register and transfer traces. Replay
decompresses their shared [record](results.json), runs the separate
[SystemVerilog checker](../../tb/cpu16_kernel_check.sv) and compares
its results and native bins against both archived runs. The report
also checks file hashes, event order and completeness offline.
`make wave3 CPU=16` includes replay.

## Rebuild and cold-boot

Use the [Linux 6.12.60 source archive](https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.12.60.tar.xz).
The [build](build.sh) checks SHA-256
`a63096b2147411d683cecbf87622bb2ff4885bac2b3641d3d4f10250c89cdcf8`
before extraction. The recorded run used Verilator 5.054, RISC-V GCC
14.2.0, GNU binutils 2.44 and dtc 1.7.2. Install the Linux host build
dependencies including flex, bison, m4, bc, libelf headers and a native C
compiler. The default cross prefix is `riscv64-linux-gnu-`.

```sh
make bootstrap
make kernel-sweep CPU=16 JOBS=4 LINUX_TAR=/path/to/linux-6.12.60.tar.xz
make report CPU=16
```

The [sweep](sweep.sh) builds a fresh kernel with the MMU, floating point
and vector support. It builds one simulator per host width, runs the
positive boots and two [guest mutations](mutants.py), then refreshes the
record after validation. The extracted kernel tree is temporary. Local
logs and raw event files remain in each host's build directory.
The mutation sites are checked against the linked instructions. A
compiler change may require reviewing the sites before collecting new
results.

## What executes

The [host testbench](../../tb/cpu16_kernel_tb.sv) provides a 16 MiB
single-hart RAM model and a 16-instruction machine-mode handoff. It loads
the uncompressed kernel at 0x80200000 and the [device tree](cpu16.dts)
at 0x80e00000. Linux clears BSS, builds its early mappings and enters
Sv39. The test checks the linked PCs for `start_kernel`, the probe,
`riscv_v_setup_vsize` and the supervisor trap handler.

Two test `task_struct` instances have separate saved register areas,
stacks and `pt_regs`. Linux's original
[vector helpers](https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git/tree/arch/riscv/include/asm/vector.h?h=v6.12.60)
select Dirty saves, mark deferred restores and move the registers.
The probe controls task order and invokes the deferred restore in
supervisor mode. A test-specific trap vector handles a timer request
after WFI, synchronous exceptions and a delegated yield ECALL. The
reference model operates on captured hardware observations. The guest
does not supply the expected register values.

The base host retains its vector subset. Both the device tree and
`misa` leave full V unadvertised. This controlled probe directly uses
the tested instructions before general discovery and normal scheduling.
See [measured results](../../validation.md#early-linux-vector-switches)
for the coverage and remaining qualification limits.
