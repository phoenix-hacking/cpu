# CPU5 executable platform and firmware

The checked-in `supervisor_demo.S` is a finite machine/supervisor/user program for the actual SystemVerilog `cpu05_soc`. It demonstrates translated user execution, protected memory, precise delegated traps, return to supervisor mode, a machine timer interrupt, console receive/transmit, and PLIC priority, pending, claim and completion. Its result is **`SV39 OK\n`**, with independently checked memory signatures. It is not a general SBI implementation or a Linux boot.

The optional external Linux probe at the end of this document currently records a **platform mismatch**, not a successful boot. Keeping that result separate makes both the working supervisor milestone and the remaining operating-system work reproducible.

## Reproduce the finite supervisor workload

From the repository root:

```sh
python3 cores/cpu05/firmware/build_image.py
make -C cores/cpu05 soc-regress
```

`build_image.py` is a deliberately small encoder for the instructions used in this one assembly file. It is not a general assembler. It produces the byte-oriented `supervisor_demo.hex`, the binary device tree `cpu05.dtb`, and `supervisor_demo.json`. The JSON includes every instruction's source text, address and encoding, the labels, and SHA-256 hashes of the assembly, image and device tree. Regenerating these files requires Python's standard library; no RISC-V cross compiler is required for this finite workload.

The image contains 222 explicit 32-bit instructions, page tables and sentinel data. It occupies 66,970 bytes, including the device tree. The SystemVerilog bench loads the image into its byte-addressed RAM and executes it through the core, translation unit, protection checks, L2 and devices. It does not call a host implementation of the program.

## The platform boundary

`cpu05_soc` connects one `cpu05_core` to the reusable write-back L2, then routes uncached device requests or external RAM requests. The external memory port uses the same held ready/valid request and response contract as the core. Only ordinary reads and writes leave the L2; LR/SC and AMOs are serialized inside it. The `instruction` request bit prevents a fetch from triggering a peripheral side effect.

| Physical address | Device or resource | Implemented behavior |
| --- | --- | --- |
| `0x80000000` onward | External RAM | Cached by the 16-byte-line L2; the surrounding system owns the RAM bounds and errors. The finite bench provides 128 KiB; the optional Linux bench provides 128 MiB. |
| `0x02000000` | Machine software interrupt | Bit 0 sets or clears the local machine software interrupt. |
| `0x02004000` | Machine timer compare | 64-bit `mtimecmp`, including byte-mask writes. |
| `0x0200bff8` | Machine time | 64-bit `mtime`, incremented once per clock. An interrupt is pending when `mtime >= mtimecmp`. |
| `0x10000000`–`0x10000007` | Byte console | An 8250-style register subset, one TX and one RX holding byte, divisor latches, interrupt enable/identification, line control/status, modem control/status and scratch. |
| `0x0c000000`–`0x0fffffff` | Interrupt controller | A small PLIC-style implementation with priorities, pending bits, two enable masks, two thresholds, claim/complete and level retriggering. |

The console's external interface is a ready/valid **byte stream**. There is no serial bit timing or baud-rate generator in this module. A transmitted byte remains valid and stable until accepted. A write to the console waits if its holding register is full and the receiver cannot accept the old byte. Reading the receive register consumes the held byte. Unsupported console widths or registers raise an access error.

The PLIC has machine and supervisor contexts at `0x0c200000` and `0x0c201000`; each context's claim/complete register is four bytes above its threshold. Enable masks are at `0x0c002000` and `0x0c002080`. Source 1 is the synchronized external interrupt input; source 10 is the console interrupt. The highest eligible priority wins, with lower source ID breaking a tie. The finite campaign exercises both contexts, priority selection, threshold masking, in-service suppression, level retriggering and final deassertion, along with held console RX traffic. It establishes these explicit transactions; broader driver interoperability and exhaustive device-register qualification remain separate work.

The device tree describes one RV64IMAFDC hart, Sv39, 128 MiB RAM, the console, timer and interrupt controller, and a 100 MHz timebase. The test clock has a 10 ns period. The lower 2 MiB of RAM are reserved for firmware in that device tree. The finite bench checks the device-tree pointer passed in the ABI; it does not run a general device-tree parser.

## What the firmware proves

The reset entry is physical `0x80000000`. Machine mode installs a trap vector, configures a 4 KiB PMP-denied region, permits the remaining implemented physical range, delegates selected synchronous exceptions and enables the machine timer interrupt. It enters supervisor mode with `a0 = 0`, `a1 = 0x80010000`, and `satp = 0`. Those register values make the firmware/next-stage boundary explicit and follow the register convention in the [Linux RISC-V boot requirements](https://docs.kernel.org/arch/riscv/boot.html).

Supervisor mode records that handoff, installs its trap vector, enables Sv39, executes `SFENCE.VMA`, and enters user mode at virtual `0x40000000`. The core walks real page tables through its physical memory interface. This workload sets the PTE A/D bits in advance; the implementation's documented software-managed A/D policy is tested separately in the architecture unit suite.

| Address or region | Purpose |
| --- | --- |
| Physical `0x80000400` | Machine trap handler |
| Physical `0x80000800` | Supervisor entry |
| Physical `0x80001000` | Supervisor completion and timer exercise |
| Physical `0x80001400` | Supervisor trap handler |
| Physical `0x80001800` | Console RX and PLIC exercise |
| Physical `0x80004000`, `0x80005000`, `0x80006000` | Sv39 root, intermediate and leaf page tables |
| Virtual `0x40000000` → physical `0x80008000` | User instruction page |
| Virtual `0x40001000` → physical `0x8000c000` | Writable user signature page |
| Virtual `0x40002000` → physical `0x8000d000` | Read-only user page |
| Virtual `0x40003000` → physical `0x8000e000` | Valid writable user mapping blocked by PMP |
| Virtual `0x40004000` | Unmapped user address |
| Physical `0x80010000` | Device tree passed in `a1` |

The user program first performs a legal store. It then deliberately attempts a store to the read-only page, a store to the PMP-denied physical page, and a load from the unmapped address. The expected causes are store page fault 15, store access fault 7 and load page fault 13. An `ECALL` supplies the fourth supervisor trap, cause 8. The handler advances past each deliberately faulting memory instruction; after the `ECALL`, it returns to the supervisor completion routine.

The completion routine programs `mtimecmp`, executes `WFI`, receives one machine timer interrupt, and returns through `MRET`. It then runs the console/PLIC sequence below, writes the final signatures, emits `SV39 OK\n`, and waits. The machine and supervisor handlers reserve registers `x28`–`x31`; this controlled program is not a general interrupt-safe firmware ABI for arbitrary applications.

## Console receive and PLIC sequence

The bench supplies bytes `0xa6` and `0x5c` through the normal console RX pins and drives the external interrupt pin. A firmware marker starts this stimulus. The receiver holds one byte, so the second byte remains valid and stable at its input while the first is occupied. An assertion checks the stimulus handshake, the bench requires nonzero held cycles, and the firmware must read both original byte values in order.

1. Firmware gives source 1 priority 2 and source 10 priority 3, enables both in the supervisor context, and sets its threshold to 3. Both pending bits become visible as `0x402`, while the supervisor interrupt output stays low.
2. Lowering the threshold to 0 exposes both sources. The first supervisor claim must return source 10, demonstrating the higher priority selection. Source 1 remains eligible, so the interrupt output stays asserted. Raising the threshold to 2 masks that remaining source. A repeated claim now returns zero while source 10 is in service.
3. Reading the first RX byte frees its holding register and admits the second byte. The UART identification and line-status reads must report receive data. Completing source 10 while that byte remains causes source 10 to become pending again. A second claim returns 10, and the second receive read returns `0x5c`. After that byte is consumed, completing the source produces no further receive interrupt. Identification and line status now report no pending console interrupt and an empty receiver.
4. Source 1 is still pending. Enabling it in the machine context asserts that context's interrupt output. Its first claim returns 1, and a repeated claim returns zero even though the external pin remains high. A second firmware marker lowers the external pin. Completion after its synchronized deassertion leaves pending and both contexts' subsequent claims at zero.
5. Firmware reads back the programmed enable masks, threshold and priority, then disables both contexts and the console interrupt. The bench checks every device result when it retires and again in flushed backing-memory signatures.

Machine and supervisor **external interrupt enables in the core remain masked** during this procedure. PLIC output transitions are checked directly; polling and claim/complete therefore add no architectural interrupt traps. The separate timer still supplies exactly one delivered interrupt. This distinguishes a pending device source, an interrupt-controller output and an interrupt actually taken by the hart.

The protocol oracle contains 44 independently specified device operations: 22 reads and 22 writes, including the final eight TX writes. One monitor checks the accepted device-side bus and another checks architectural retirement. Both must observe the exact sequence, address, direction, access size and write bytes; reads must match hand-derived values. The oracle never invokes the DUT's priority selection or UART state helpers.

## Independently checked result

The bench checks retirement order, privilege at the trap boundaries, cause and faulting address, the exact console bytes, memory effects, and the post-flush backing-memory contents. It exercises RAM response delays and console backpressure. It waits for the halted final state, flushes the L2, and then verifies the physical signatures, all 24 device result words and both protected sentinels.

| Signature address | Required value |
| --- | --- |
| `0x8000c000` | `0` — hart ID supplied to supervisor entry |
| `0x8000c008` | `0x80010000` — device-tree pointer |
| `0x8000c010` | `0` — `satp` at supervisor entry |
| `0x8000c018` | `0x12345678` — legal user store |
| `0x8000c020` | `4` — synchronous user traps handled by supervisor mode |
| `0x8000c028` | `1` — machine timer interrupt handled |
| `0x8000c030` | `0x43505535` — completion marker |
| `0x8000c038` | `0` — machine-handler failure field |
| `0x8000d000` | `0x1122334455667788` — read-only sentinel unchanged |
| `0x8000e000` | `0x8877665544332211` — PMP-denied sentinel unchanged |

The device signature words occupy `0x8000c040` through `0x8000c0f8`:

| Address | Required value and observation |
| --- | --- |
| `0x8000c040` | `2` — both stimulus markers completed; initially written as `1` |
| `0x8000c048` | `0x402` — both sources pending while threshold masks them |
| `0x8000c050` | `10` — higher priority supervisor claim |
| `0x8000c058` | `0` — no repeated claim while source 10 is in service and source 1 is masked |
| `0x8000c060` | `2` — only the external source remains pending |
| `0x8000c068` | `0xa6` — first receive byte |
| `0x8000c070` | `4` — UART identification reports receive data |
| `0x8000c078` | `0x61` — transmitter empty, receiver full |
| `0x8000c080` | `0x402` — completion re-pends the still-asserted RX source |
| `0x8000c088` | `10` — second supervisor claim |
| `0x8000c090` | `0x5c` — second receive byte |
| `0x8000c098` | `1` — UART has no remaining interrupt |
| `0x8000c0a0` | `0x60` — transmitter empty, receiver empty |
| `0x8000c0a8` | `2` — only the external source remains pending |
| `0x8000c0b0` | `1` — machine-context external claim |
| `0x8000c0b8` | `0` — no repeated external claim before completion |
| `0x8000c0c0` | `0` — no pending source after deassertion and completion |
| `0x8000c0c8` | `0` — empty machine claim |
| `0x8000c0d0` | `0` — empty supervisor claim |
| `0x8000c0d8` | `2` — machine enable readback |
| `0x8000c0e0` | `0x402` — supervisor enable readback |
| `0x8000c0e8` | `2` — supervisor threshold readback |
| `0x8000c0f0` | `3` — console-source priority readback |
| `0x8000c0f8` | `0x504c4943` — device sequence completed |

Each completed campaign reports 1,194 explicit checks, 233 architectural events, four synchronous user traps, one machine timer interrupt, eight transmitted console bytes, 88 L2 hits, 132 misses and 20 writebacks. The device sequence additionally requires exactly two accepted RX bytes, 44 device operations, three nonzero claims, three completions, five pending-register reads, two supervisor interrupt rises/falls and one machine interrupt rise/fall. The workload also causes 76 external accesses in its page-table region. These counts describe this finite image and cache configuration; they are not general IPC or performance claims. Exact seeds and delay settings belong to the generated validation record.

## Optional external Linux probe: recorded platform mismatch

`fetch_linux.py` can retrieve one hash-pinned external OpenSBI/Linux/initramfs bundle from [WadeGao/rv64_emulator v1.0.0](https://github.com/WadeGao/rv64_emulator/releases/tag/v1.0.0). The original external binary is kept outside version control. Its size is 19,651,624 bytes and its SHA-256 is:

```text
35a4a94915094551a3e9b368afb900f66b38bce9ed24c45bf4f2c2eab96fbe80
```

The optional bench supplies a real boot ROM at `0x1000`, sets `a0 = 0` and `a1 = 0x87f00000`, and enters the bundle at `0x80000000`. It supplies 128 MiB of RAM and the CPU5 device tree. All instructions run on the same frozen CPU5 RTL. The bench only declares success after a Linux banner, an init-process announcement, user-mode execution and the output of a command run by a guest shell; reaching OpenSBI or printing a banner alone does not pass it.

The downloaded bundle nevertheless selects its **embedded device tree**, at image offset `0x23000` / physical `0x80023000`, instead of the supplied CPU5 tree. That 2,568-byte embedded tree describes a Xilinx UARTLite at `0x60100000` and a `ttyUL0` console. The publisher's [build script](https://github.com/WadeGao/rv64_emulator/blob/master/scripts/build_kernel.sh) uses `FW_FDT_PATH`, and its [device-tree source](https://github.com/WadeGao/rv64_emulator/blob/master/dts/rv64_emulator.dts) describes that different platform.

The bounded execution reaches OpenSBI initialization, handles optional-CSR probing traps, and then takes a load access fault at PC `0x80012478`, faulting address `0x60100008`. That address is the embedded tree's UARTLite status register and is outside the CPU5 device map. Execution subsequently stays in the firmware error path. **No Linux banner, Linux supervisor handoff, or user shell was observed.** This is an integration diagnosis, not a passing Linux result or evidence of complete SBI compatibility. The captured log and exact probe metadata are in `linux-probe.log` and `linux-probe.json` beside this document.

To reproduce this known failing probe from the repository root:

```sh
python3 cores/cpu05/firmware/fetch_linux.py
.tools/python/verilator/bin/verilator --binary --timing --assert -Wall -j 1 \
  --top-module cpu05_linux_tb --Mdir build/cpu05/linux -o cpu05_linux_tb \
  cores/cpu05/rtl/cpu05_pkg.sv cores/cpu05/rtl/cpu05_fp_pkg.sv \
  cores/cpu05/rtl/cpu05_fp_execute.sv cores/cpu05/rtl/rv64c_decode.sv \
  cores/cpu05/rtl/rv64_execute.sv cores/cpu05/rtl/cpu05_pmp.sv \
  cores/cpu05/rtl/cpu05_csr.sv cores/cpu05/rtl/cpu05_mmu.sv \
  cores/cpu05/rtl/cpu05_engine.sv cores/cpu05/rtl/cpu05_core.sv \
  cores/cpu05/rtl/cpu05_l2.sv cores/cpu05/rtl/cpu05_soc.sv \
  cores/cpu05/tb/cpu05_linux_tb.sv
build/cpu05/linux/cpu05_linux_tb +MAX_CYCLES=50000000
```

This optional diagnostic is excluded from the passing regression gates and intentionally exits with a watchdog failure for this incompatible image. A subsequent Linux milestone needs a pinned OpenSBI/kernel/initramfs build for this CPU5 map, with its exact configuration and toolchain recorded. It must use the supplied device tree or embed a matching one, enable the implemented console driver, exercise the SBI timer path, and reach a checked user-mode command. The [OpenSBI generic/QEMU platform documentation](https://github.com/riscv-software-src/opensbi/blob/master/docs/platform/qemu_virt.md) and [Linux boot requirements](https://docs.kernel.org/arch/riscv/boot.html) are the starting contracts; neither substitutes for executing that matching guest on this RTL.
