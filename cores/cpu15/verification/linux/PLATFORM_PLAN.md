# CPU15 Linux/Sv39 platform acceptance

The reference runner in `reference/` exercises the existing one-hart **CPU5** SoC. Its result cannot graduate CPU15. The inherited-compatibility result remains a separate archive; do not change its source list or rerun its accepted cases.

The frozen CPU15 policy-core adapter under `verification/inherited-platform` plugs into the CPU13 SMP shell and CPU6 fabric. Keep the current two fabric-owned MSIP words at `0x02000000` and `0x02000004`; do not mirror them behind the backing-memory port. The shell already ORs each internal MSIP into bit 3 of its hart's IRQ input. The fixture's 64 KiB DRAM window is not a Linux platform.

A separate Linux harness needs the following contract before an SMP boot result is accepted:

| Resource | Required behavior |
| --- | --- |
| 128 MiB DRAM at `0x80000000` and ROM at `0x1000` | Persistent shared backing store with bounded address checks, held responses, stable byte strobes, and independent ownership for instruction and data traffic; the ROM must pass each real hart ID. |
| 8250-style UART at `0x10000000` | Explicit byte operations, no side effects on instruction reads, and correct RX/TX backpressure. Use the real driver and test its architectural interrupt delivery independently, not merely a pending flag. |
| `mtime` at `0x0200bff8`; `mtimecmp` at `0x02004000` and `0x02004008` | One 100 MHz counter drives the core time input and both compare paths; only the targeted hart gets machine timer IRQ bit 7. Demonstrate delivery through SBI TIME to S-mode. |
| PLIC at `0x0c000000` | Distinct M/S contexts per hart and consistent FDT order, source 10 for UART, correct supervisor interrupt routing, claim/complete and level retrigger. |
| Device tree at `0x87f00000` | Derive two CPU nodes and context phandles from the map above. Reserve resident firmware; advertise Sv39 and only supported extensions. The RV64 kernel payload starts at aligned `0x80200000`. |

Prove held MMIO responses and byte masks, per-hart timer targeting, platform IRQ delivery, secondary startup via SBI HSM, and non-destructive fetches before a long Linux workload. Then require a checked U-mode Sv39 workload with shared-memory progress and observed execution on both harts, not just a Linux banner or a count from the device tree. Validate the compatible baseline profile and then explicitly test the final enabled CPU15 profile once recovered. Record source revision, filelists, effective policy profile, FDT, firmware, kernel, init payload and toolchain hashes with bounded logs.

This gate concerns Linux and conventional virtual memory. H-extension/KVM host–guest boot is introduced separately at CPU23.
