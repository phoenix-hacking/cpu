# CPU15 boot-platform timer

This isolated, synthesizable peripheral is intended for the CPU15 SMP boot
fixture. It shares a single free-running `mtime` and has two separately written
compares. Wire `time_o` to the shell's `time_i`; wire the two `mtip_o` bits to
bit 7 of the corresponding hart IRQ vectors. Keep fabric-owned MSIP unchanged.
UART, PLIC, DRAM, and architectural SBI delivery on CPU15 are separate gates.

The slave accepts aligned data words and doublewords, returns 64-bit aligned
bus data, honors byte strobes, and preserves the response while backpressured.
Unsupported widths, out-of-lane writes, misalignments, atomic requests,
instruction accesses, and non-timer addresses return an error. A 100 MHz
fixture clock yields the 100 MHz timebase specified in the platform plan.

From the repository root, using Verilator 5.054:

```sh
m=cores/cpu15/verification/linux/platform
verilator --binary --timing --assert -Wall -Wno-UNUSEDPARAM -Wno-UNUSEDSIGNAL \
  -j 2 --top-module cpu15_boot_timer_tb --Mdir /tmp/cpu15-boot-timer \
  -o timer_tb cores/cpu05/rtl/cpu05_pkg.sv "$m/cpu15_boot_timer.sv" "$m/cpu15_boot_timer_tb.sv"
/tmp/cpu15-boot-timer/timer_tb
```

The standalone run passed **86 checks**, including exact-deadline hart
selection, distinct compares, partial writes, held responses and invalid
accesses without side effects. See [the run log](timer.log). This is not yet a
test through the CPU15 fabric or through architectural interrupt retirement.
