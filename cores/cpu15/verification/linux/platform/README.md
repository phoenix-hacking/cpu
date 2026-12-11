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

## Fabric boundary

`cpu15_boot_timer_route` registers the owner of each outstanding response and
passes non-timer memory requests on unchanged. The dedicated test drives
both hart ports of the actual CPU6 fabric used in the CPU15 compatibility
shell, without instantiating the cores. Its **38 checks** cover cross-hart
compare writes, fabric-owned MSIP, rejected instruction reads to the timer,
ROM bypass, and held responses. See [the result](timer-route.json) and
[run log](timer-route.log).

```sh
m=cores/cpu15/verification/linux/platform
verilator --binary --timing --assert -Wall -Wno-UNUSEDPARAM -Wno-UNUSEDSIGNAL \
  -Wno-PINCONNECTEMPTY -j 3 --top-module cpu15_boot_timer_route_tb \
  --Mdir /tmp/cpu15-boot-timer-route -o timer_route_tb \
  cores/cpu05/rtl/{cpu05_pkg,cpu05_l2}.sv \
  cores/cpu06/rtl/{cpu06_pkg,cpu06_l1,cpu06_fabric}.sv \
  "$m"/cpu15_boot_timer{,_route,_route_tb}.sv
/tmp/cpu15-boot-timer-route/timer_route_tb
```

Neither test proves architectural interrupt delivery on a CPU15 hart.

## Architectural machine-timer delivery

An independent ROM on the real pair of CPU15 policy cores programs both hardware
compares and checks the actual architectural machine timer interrupt. Each hart
retired exactly one machine timer trap and wrote its own mailbox signature. Both
compares were cleared at completion after 1,651 cycles. A deliberate wrong
signature was rejected. This uses the centralized inherited compatibility
profile, with value prediction/runahead disabled, and the CPU14 compatibility
variant of the CPU13 SMP shell. It does not establish supervisor timer delivery
on CPU15, CPU15 Linux userspace, or the final speculation-enabled profile.

From the repository root run
`bash cores/cpu15/verification/linux/platform/run-harts.sh`.
See the [machine-timer result](hart-interrupt.json),
[positive log](hart-interrupt.log), and [negative log](hart-interrupt-negative.log).

## Console and interrupt controller

The no-FIFO byte-stream UART supplies a level interrupt to PLIC source 10.
The four contexts are ordered M0, S0, M1 and S1. The companion device tree
compiles with these same PLIC, UART and timer addresses. The isolated console
and PLIC route passed **181 checks** covering divisor access, TX backpressure,
RX and TX interrupt acknowledgement, context thresholds, claim ownership,
protection against instruction-read side effects, and bypass memory responses.
These are device-level checks, not architectural external interrupt delivery
or a Linux console-driver run.

```sh
m=cores/cpu15/verification/linux/platform
verilator --binary --timing --assert -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
  -j 3 --top-module cpu15_boot_console_irq_tb --Mdir /tmp/cpu15-console-irq \
  -o console_irq_tb cores/cpu05/rtl/cpu05_pkg.sv \
  "$m"/cpu15_boot_{uart,plic,console_irq,console_irq_tb}.sv
/tmp/cpu15-console-irq/console_irq_tb
dtc -I dts -O dtb "$m/cpu15-boot.dts" -o /tmp/cpu15-boot.dtb
```

See [the console and PLIC test log](console-irq.log).

## Architectural external interrupt delivery

The integrated boot SoC connects the actual CPU15 cores and coherent fabric
to the timer, UART, and PLIC. The bare-metal ROM drove the UART transmitter
empty interrupt through the PLIC, first to hart 0 in machine mode (cause 11)
and then to hart 1 in supervisor mode (cause 9). Each handler claimed and
completed UART source 10; the final monitor checked both IRQ pins were clear.
The centralized compatibility profile passed in 3,405 cycles, with value
speculation and runahead disabled. Changing the expected supervisor cause
was rejected. This qualifies architectural external interrupts, not OpenSBI
HSM or Linux SMP boot.

Reproduce from the root with
`bash cores/cpu15/verification/linux/platform/run-ext-irq.sh`.
See the [receipt](ext-irq.json), [positive log](ext-irq.log), and
[negative log](ext-irq-negative.log).

## Boot-board transport epoch barrier

The separate [boot epoch fixture](epoch/README.md) verifies provider
drain and certified tag reuse on the actual CPU15 board within its defined
provider contract. A 64-tag calibration crossed 125 epochs on hart 0 and
checked final copy bytes with zero stale responses. This test does not
establish default-limit OpenSBI HSM or Linux SMP.

## Resumable simulation

The [checkpoint runner](checkpoint/README.md) restores the actual CPU15
board simulation in a new process with the exact same input identity.
A saved/resumed bare-metal copy test matches uninterrupted execution at
the same cycle and retirement counts. This is not Linux boot evidence.

The [compact normal-limit HSM test](epoch/README.md#actual-two-hart-opensbi-hsm)
also starts the second actual CPU15 hart and verifies coherent shared
memory in supervisor mode. Linux SMP and userspace remain separate.
