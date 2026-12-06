# CPU4 protected bare-metal demonstration

This is an executed MCU workload for the [CPU4 platform contract](../verification/contract.md). It loads at physical address zero in the external RAM endpoint, configures the real CSR/PMP hardware, performs DMA and device operations, enters U mode, handles deliberate exceptions, sleeps with WFI and handles a timer interrupt. It is **not an RTOS workload** and does not claim an immutable boot-ROM implementation.

## Run it

From the repository root:

```sh
make soc-test CPU=4 SEED=1 MAX_DELAY=7 JOBS=2
make soc-test CPU=4 SEED=37 MAX_DELAY=31 JOBS=2
```

The companion SystemVerilog bench loads `cores/cpu04/firmware/protected_demo.hex` into its independently owned byte memory. A `+FIRMWARE=/absolute/path/image.hex` simulation plusarg selects a replacement image; the current bench expects the declared 1,792-byte layout and the same demonstration protocol. Changing the workload requires updating its reference expectations as well.

`protected_demo.S` contains the full instruction listing. `protected_demo.hex` contains little-endian bytes, one byte per line. `protected_demo.json` records the fixed entry point, labels, image hash and completion protocol. `build_image.py` regenerates all three without requiring a cross compiler:

```sh
python3 cores/cpu04/firmware/build_image.py
```

The small host encoder constructs this one workload. It is not used as an ISA oracle. Core and SoC execution are checked by the independent SystemVerilog architectural reference. The instruction listing can also be used to construct a conventional RISC-V assembler/linker workflow at load address zero; this milestone does not claim to have built or validated a particular GCC/LLVM toolchain.

## What the firmware does

1. It installs an M-mode trap handler at `0x400`, sets GPIO output to `0xa5`, and writes `B` to the console FIFO.
2. It writes two words into the permanently uncached shared window at `0x20000000`, starts an eight-byte DMA copy to `0x20000100`, polls completion and checks the copied data.
3. It programs PMP through real CSR instructions. An OFF entry supplies a TOR lower bound; the next entry grants U read/execute permission only for `0x600–0x6ff`; a NAPOT entry grants read/write permission for the 16 KiB shared window. No PMP entry grants U access to the device pages.
4. MRET enters U code at `0x600`. A deliberate store of `0x55` to GPIO must raise store-access cause 7 before reaching the peripheral. The machine handler advances mepc by four and returns to U. GPIO remains `0xa5`.
5. U code loads and updates allowed shared memory, then executes ECALL. The handler records this event, sets MPP to M and returns to the M-mode continuation.
6. M firmware checks its trap counts and user-written result, programs a future timer compare, enables MTIE/MIE and executes WFI. The timer handler moves the compare out of range, records one tick and returns.
7. Firmware writes `OK` and newline to the console, then stores `0xc0040004` at `0x20003ff0`. Failure paths write `0xbad00004` instead. A terminal loop keeps the hart at a valid architectural boundary for the bench's halt, single-step and resume checks.

The complete console is `BOK\n`. The SoC bench also checks the success signature, exactly three trap entries (denied U store, U ECALL, timer interrupt), all eight DMA writes, the protected GPIO value, actual WFI sleep cycles, and absence of duplicate/unmatched device operations. It independently predicts timer reads at their acceptance edge; the CPU's eventual register value does not initialize its reference result.

## Register use and learning exercises

The demonstration reserves x3–x7 for console/timer/GPIO/DMA/shared-memory bases, x20 for timer ticks, x21 for denied-store count, x22 for the U ECALL flag, and x23 for unexpected-trap status. The handler uses x25–x27 as scratch. This simple fixed-register convention makes the state transitions visible; it is not a general interrupt ABI or C calling-convention implementation. A reusable firmware runtime should save and restore the appropriate interrupted context before running arbitrary handler code.

Useful extensions are to add a saved-register trap frame, measure timer-interrupt latency around divide and long memory waits, allow a restricted U device region, or build an RTOS port with a declared version and actual executed workload. Cached-buffer DMA experiments require a different ownership policy: this design deliberately restricts DMA to the uncached shared window and rejects access to the CPU's cacheable RAM.
