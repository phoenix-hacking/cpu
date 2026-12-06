# CPU4 protected MCU architecture and platform contract

CPU4 attaches machine/user privilege, architectural CSRs and physical memory protection to the **same cached five-stage RV32IMC pipeline implemented for CPU3**. `cpu04_soc` adds a timer, byte console, GPIO, a bounded DMA engine and a three-master interconnect. The core, devices, bus models, architectural reference and checkers are SystemVerilog. The executed workload is the [protected bare-metal demonstration](../firmware/README.md).

This is the implemented contract, not a declaration that every curriculum graduation gate has closed. The platform does not yet boot an RTOS, implement supervisor mode or virtual memory, include immutable boot ROM, serialize UART bits onto a physical wire, or implement the standard external RISC-V Debug Specification. WFI stops instruction fetching; physical clock gating and CDC/RDC signoff remain later implementation work.

The normative ISA snapshot remains **20250508**, including [machine-level architecture v1.13](https://docs.riscv.org/reference/isa/v20250508/priv/machine.html) and [Zicsr v2.0](https://docs.riscv.org/reference/isa/v20250508/unpriv/zicsr.html). The stage follows CPU4 in the supplied *Comprehensive Architecture Map for the 28-CPU RISC-V SystemVerilog Curriculum*. The supplied retirement/recovery and address-translation reports motivate precise architectural boundaries and independent DMA protection. [CPU3's contract](../../cpu03/verification/contract.md) defines inherited integer/compressed/multiply-divide/cache behavior and its explicit cache-error execution-environment policy.

## Integration and ownership

| Module | Responsibility |
|---|---|
| `cpu04_core` | Reuses `cpu03_system` with privilege enabled; applies PMP and physical memory attributes before cache access; exposes Harvard word buses |
| `cpu04_csr` | M/U state, CSR old-value/read-modify-write semantics, trap/return state, counters and interrupt eligibility |
| `cpu04_pmp` | Independent combinational byte-range matcher, shared by instruction/data demand and line-allocation queries |
| `cpu04_soc` | Combines the core, peripheral slave, DMA master and fabric; synchronizes external interrupt levels |
| `cpu04_peripherals` | Timer, software interrupt register, console FIFOs, GPIO and byte-copy DMA |
| `cpu04_fabric` | Round-robin admission, retained transaction owner, response routing, deterministic decode errors and a separate DMA firewall |
| `cpu04_pkg` | CSR snapshot, bus request/response types and the fixed memory-map constants |

`cpu04_core` preserves CPU3's named Harvard memory and retirement ports. Its additional inputs are synchronous `time_i`, `irq_software_i`, `irq_timer_i`, `irq_external_i`, and `debug_halt_i/debug_resume_i/debug_step_i`. `csr_o` exposes architectural state; `control_o` exposes the CPU3 privileged event interface; `sleeping_o` exposes WFI state. These observations do not give software extra architectural privileges.

`cpu04_soc` merges I-cache, D-cache and DMA traffic into a single external word request/response port. The external memory endpoint supplies backing RAM or a board memory controller and owns its latency/error behavior. Simulation preloads the firmware image into the endpoint's RAM at address zero. There is one retained fabric owner from admission through response consumption, so no response ID is necessary in this initial platform.

## Physical address map

| Address range | Size | CPU attribute | Execution | DMA |
|---|---:|---|---|---|
| `0x00000000–0x0000ffff` | 64 KiB | Cacheable RAM, subject to PMP | Subject to PMP X permission | Denied |
| `0x10000000–0x10000fff` | 4 KiB aperture | Uncached console registers | Denied before fetch | Denied |
| `0x10001000–0x10001fff` | 4 KiB aperture | Uncached timer/software interrupt registers | Denied | Denied |
| `0x10002000–0x10002fff` | 4 KiB aperture | Uncached GPIO registers | Denied | Denied |
| `0x10003000–0x10003fff` | 4 KiB aperture | Uncached DMA control/status registers | Denied | Denied |
| `0x20000000–0x20003fff` | 16 KiB | Permanently uncached shared RAM, subject to PMP | Denied by the platform attribute | Read/write allowed |
| All other addresses | — | Unmapped; data requests receive an error | Denied before fetch | Denied |

An aperture does not make every register offset valid: undocumented device offsets return an error. External word requests are aligned, reads return one 32-bit little-endian word, and writes carry byte strobes. Core load/store alignment is checked before access. The device register interface has word-read side effects; a byte/halfword load still performs one aligned device-register read before the core extracts its requested lanes.

The memory endpoint must hold a response until `valid && ready`, return exactly one response per accepted request, and suppress the effects of a write beat that it reports as failed. The fabric retains the complete request while its target stalls. An MMIO operation changes a device only at the peripheral request handshake; waiting for or holding the response cannot repeat it.

### Noncoherent DMA ownership

DMA uses only the statically uncached shared window. The same physical bytes have no cacheable alias in this platform, so neither a stale CPU cache line nor a later dirty writeback can overwrite DMA results in that window. Software writes source bytes, starts the descriptor through MMIO, waits for completion, then reads the destination. Software must not modify the descriptor's source or destination while DMA owns them.

DMA attempts to use the cacheable RAM region are rejected, including requests for buffers that are currently cached or dirty in the CPU. This milestone therefore implements an explicit uncached ownership policy; it does not demonstrate cache-coherent DMA or arbitrary cached-buffer maintenance. CPU PMP is checked only for CPU accesses. DMA descriptor validation and a second check at the fabric's DMA-master boundary independently restrict DMA to shared RAM.

## CSR and privilege semantics

The hart resets in M mode. Only M and U are supported, with fixed RV32 little-endian operation. `misa` reads `0x40101104` (RV32 plus I/M/C/U); writes are legal and ignored. Zicsr and Zifencei are documented separately from `misa` extension-letter bits.

| CSR | Implemented behavior |
|---|---|
| `mstatus` `0x300` | MIE bit 3, MPIE bit 7, MPP bits 12:11, MPRV bit 17, TW bit 21; all other bits read zero |
| `misa` `0x301` | Fixed WARL value `0x40101104` |
| `mie` `0x304` | Writable MSIE/MTIE/MEIE bits 3/7/11; remaining bits zero |
| `mtvec` `0x305` | Four-byte base alignment; modes 0 direct and 1 vectored; other mode writes become direct |
| `mcounteren` `0x306` | CY/TM/IR bits 0/1/2 control U access to cycle/time/instret aliases |
| `mstatush` `0x310` | Fixed zero, writes ignored |
| `mcountinhibit` `0x320` | CY and IR bits 0/2 inhibit mcycle/minstret increments |
| `mscratch` `0x340` | Full 32-bit read/write scratch register |
| `mepc` `0x341` | Full 32-bit value with bit zero forced to zero; IALIGN is 16 |
| `mcause`, `mtval` `0x342–0x343` | Full 32-bit read/write trap state |
| `mip` `0x344` | Live MSIP/MTIP/MEIP bits; writes accepted but cannot modify the device-owned levels |
| `pmpcfg0–3` `0x3a0–0x3a3` | Sixteen eight-bit PMP configurations |
| `pmpaddr0–15` `0x3b0–0x3bf` | Sixteen PMP address registers; bits 31:30 fixed zero for the implemented 32-bit physical address space |
| `mcycle/mcycleh` `0xb00/0xb80` | Writable 64-bit cycle counter through independent RV32 halves |
| `minstret/minstreth` `0xb02/0xb82` | Writable 64-bit successful-instruction counter through independent RV32 halves |
| `cycle/time/instret`, high halves `0xc00–0xc02`, `0xc80–0xc82` | Read-only aliases; time comes from the platform timer |
| `mvendorid/marchid/mhartid/mconfigptr` `0xf11/0xf12/0xf14/0xf15` | Read-only zero |
| `mimpid` `0xf13` | Read-only one |

All other CSR addresses are illegal. An access below a CSR's encoded privilege level is illegal. Attempted writes to read-only CSR addresses are illegal even when the supplied runtime data is zero. MPP accepts only U (`00`) and M (`11`); other encodings become U. Reserved PMP `R=0,W=1` writes clear W, and reserved PMP configuration bits read zero.

CSRRW[I] always writes and suppresses its read when rd is x0. CSRRS/CSRRC suppress writes when the *encoded* rs1 is x0; their immediate variants suppress writes when the encoded immediate is zero. A nonzero register containing zero still requests a write. Reads return the old value at the architectural WB edge. Illegal accesses change neither CSR state nor a destination register.

Every CSR instruction, MRET, WFI, FENCE and FENCE.I uses the CPU3 serialization barrier: older instructions finish, dirty D-cache lines are written back and invalidated, outstanding instruction ownership drains, and I-cache state is invalidated before the operation commits. This conservative policy has a visible cost, including for read-only CSR accesses. It also prevents a PMP/privilege change from leaving younger demands or obsolete dirty-line ownership behind. A failed maintenance writeback follows CPU3's explicit teaching policy: the serializing instruction reports store-access cause 7 and the failed victim word address, with retained dirty data available for recovery.

`mcycle` advances on every active clock, including WFI/debug halt, unless inhibited. `minstret` advances for successful instruction retirement, including CSR, MRET and WFI, but not for synchronous traps or interrupt entries. An explicit counter write suppresses that counter's increment at the same edge. Low and high half accesses are independent. The retirement trace's `order` counts successful instructions separately from software-writable/inhibitable `minstret`.

## PMP and cache boundaries

All sixteen entries support OFF, TOR, NA4 and NAPOT, with four-byte granularity. The lowest numbered entry intersecting any byte determines the result. That entry must contain the entire requested byte range; a partial match fails even for M mode. Unlocked matching M accesses bypass R/W/X checks. Locked entries enforce permissions in both modes. If no entry matches, M is allowed and U is denied.

L locks configuration and address until cold reset. A locked TOR entry additionally locks the preceding entry's address register, including when that preceding entry is OFF. Widened range arithmetic prevents an access or descriptor from obtaining permission by wrapping around the 32-bit address space.

Instruction and data demand permissions are checked **before every cache lookup**, including cache hits. Fetch first checks a two-byte range; after recognizing a 32-bit instruction it checks the complete four-byte range at the original PC. A denied upper half/full range reports instruction-access cause 1 with the original instruction PC and `mtval=PC+2`. Loads/stores check their effective byte address and complete byte count; MPRV selects MPP for data permissions without changing instruction privilege.

Separate aligned 16-byte permission/attribute queries gate line allocation. A permitted demand whose entire line is not permitted uses the uncached word path. Device accesses never trigger line fills. Access denial produces a fault response locally and cannot reach an external target. Trap/interrupt entry may preserve dirty lines belonging to already committed stores; later demands are still checked under the current privilege, and the next CSR/return barrier resolves ownership before permission state changes.

## Traps, interrupts and WFI

At a synchronous trap, older instructions have completed and the faulting instruction has no register or store effect. Younger work is discarded. CPU4 records the faulting PC in mepc, the cause in mcause, and the defined diagnostic value in mtval. It copies current privilege to MPP, MIE to MPIE, clears MIE, enters M and redirects to mtvec. ECALL uses cause 8 in U and 11 in M. EBREAK, including compressed EBREAK, enters the machine trap handler; it does not terminate CPU4 simulation or invoke external debug.

MRET is legal only in M. It redirects to mepc, restores privilege from MPP and MIE from MPIE, sets MPIE, clears MPP to U, and clears MPRV when returning to U. Nested software must save and restore the single machine trap-state stack explicitly.

MSI/MTI/MEI are level interrupts, with decreasing priority **MEI, MSI, MTI**. Eligibility requires the individual mie bit; M additionally requires mstatus.MIE, while U does not. The engine stops the frontend, drains current EX/MEM/WB work and all presented/accepted fetch ownership, then rechecks live eligibility at the entry boundary. An older synchronous fault wins. The interrupt record has `insn=0`, the next architectural PC, the interrupt bit in cause, zero tval and the handler target as next_pc. Vectored mode adds four times the interrupt cause number to mtvec's base; synchronous traps always use the base.

WFI retires and stops fetch. A locally enabled pending interrupt wakes it even when global MIE is clear. Wake does not itself imply a trap: execution can resume after WFI if global eligibility is absent. U WFI is supported when TW=0 and traps immediately as illegal when TW=1. This is a defined sleep/wake behavior, exercised by the firmware and core regression.

## Device register map

All listed offsets are relative to the page base. Unknown offsets and writes to explicitly read-only registers return an error without the requested register effect. Byte strobes merge writable fields; reserved fields are ignored. A device error still receives exactly one response.

### Console FIFO at `0x10000000`

The console uses synchronous byte `valid/ready/data` ports for RX and TX. Each FIFO holds four bytes. It deliberately specifies a transport suitable for simulation and an external serial adapter; no baud generator, start/stop bits or parity are implied.

| Offset | Register | Semantics |
|---|---|---|
| `0x00` | TXDATA | Write lane zero enqueues its low byte; a full FIFO stalls acceptance until space exists. Read returns zero. Writes with lane zero disabled have no enqueue effect. |
| `0x04` | RXDATA | Read returns bit 31 valid and bits 7:0 byte, popping once if nonempty; empty reads return zero. Writes error. |
| `0x08` | STATUS | RO: TX count bits 2:0, RX count bits 10:8, TX full bit 16, RX nonempty bit 17. |
| `0x0c` | IRQ_ENABLE | Bit 0 enables RX-nonempty level IRQ; bit 1 enables TX-empty level IRQ. |

RX ready deasserts while full, so the peer must retain a pending byte until handshake. Simultaneous push/pop updates count once. A read response held under backpressure cannot pop another byte. FIFO output order follows accepted writes, independent of bus wait time.

### Timer at `0x10001000`

| Offset | Register | Reset / semantics |
|---|---|---|
| `0x00`, `0x04` | MTIME low/high | Reset zero; independent byte-writable halves |
| `0x08`, `0x0c` | MTIMECMP low/high | Reset all ones; MTIP is the unsigned level `mtime >= mtimecmp` |
| `0x10` | MSIP | Bit zero controls software interrupt level; reset zero |
| `0x14` | CONTROL | Bit zero enables timer increment; reset one |

The timer increments each active platform clock while enabled, including CPU sleep and debug halt. An MTIME write suppresses that edge's increment and replaces only the selected half/byte lanes. Compare writes do not freeze the timer. RV32 high/low accesses are not atomic. Read high/low/high and retry if high changed; when updating compare, write low all ones, write high, then write final low to avoid an unintended intermediate early compare. The external software-interrupt pin is ORed with MSIP; it must be deasserted by its source to clear that contribution.

### GPIO at `0x10002000`

| Offset | Register | Semantics |
|---|---|---|
| `0x00` | OUTPUT | Byte-writable 32-bit output, reset zero |
| `0x04` | INPUT | RO, two-flop synchronized input bits |
| `0x08` | IRQ_ENABLE | Per-bit rising-event interrupt mask |
| `0x0c` | PENDING | Latched rising events, write-one-clear; a simultaneous new edge wins over clear |

Each input bit is synchronized independently. This does not make simultaneous multi-bit asynchronous updates an atomic sampled word. Pending events are captured regardless of their interrupt enable. The external interrupt level is the OR of enabled GPIO pending bits, console interrupt levels, enabled DMA completion and the synchronized external interrupt pin.

### DMA at `0x10003000`

| Offset | Register | Semantics |
|---|---|---|
| `0x00`, `0x04` | SOURCE, DESTINATION | Full 32-bit byte addresses |
| `0x08` | LENGTH | Unsigned byte count |
| `0x0c` | COMMAND | Write lane-zero bit 0 to start; reads zero |
| `0x10` | STATUS | BUSY bit 0, DONE bit 1, ERROR bit 2, error code bits 15:8; DONE/ERROR are W1C |
| `0x14` | IRQ_ENABLE | Bit zero enables DONE level interrupt |
| `0x18` | BYTES_DONE | RO count of successfully acknowledged copied bytes |

Writes to SOURCE, DESTINATION, LENGTH or COMMAND while busy return an error and leave the running descriptor unchanged. Status acknowledgement and interrupt-enable accesses remain available. Starting a descriptor clears prior done/error/byte-count state. Zero length completes without memory access, even if its addresses would otherwise be invalid. A nonzero source/destination range must lie entirely within shared RAM; overflow and range failures complete with error code 1 before issuing traffic. Identical valid source/destination ranges complete without traffic and report LENGTH bytes done. Other overlapping ranges are rejected with code 2; this engine is not a `memmove` implementation.

The engine copies one byte at a time: aligned word read, capture source lane, aligned one-lane write, wait for completion, advance. A read or write bus error stops the descriptor with code 3. BYTES_DONE records the successfully written prefix; completed prior writes are not rolled back. DONE is asserted for success or error, and ERROR remains until W1C, a new start or reset.

## Arbitration, debug and reset

The fabric admits one I/D/DMA master and advances its round-robin pointer after that transaction completes. A continuously requesting master is admitted after at most two other completed transactions. This progress bound assumes the current target eventually accepts/responds and its master eventually consumes the response. A console FIFO held full by a peer that never drains TX can therefore stall the shared fabric; no timeout or preemptive bus cancellation is implemented.

The course-local debug interface accepts synchronous halt, resume and step controls. Halt drains instructions and outstanding fetches before asserting `control_o.debug_halted` and `halted_o`. Resume continues at the architectural boundary PC. Step admits one instruction, including a possible synchronous fault, then returns to halt; interrupt entry is deferred during the step. Timer and DMA activity continue while the CPU is halted. This interface has no DMI/JTAG transport, debug CSRs, triggers or external Debug Specification compliance claim.

Only joint cold reset is supported: assert `rst_ni` through an active clock edge and reset the CPU, caches, CSR/PMP state, devices, DMA, fabric and external memory transaction endpoint together. All in-flight ownership is canceled; PMP locks clear; privilege returns to M; timer/console/GPIO/DMA state takes its documented reset values. Reset does not undo a write already completed at a device or RAM. Backing memory contents are owned by the endpoint and may retain a preloaded image. Core-only/peripheral-only warm reset with transactions surviving across it is outside this contract.

## Executable verification boundaries

The independent core reference checks RV32IMC execution, CSR/WARL/counter state, PMP, traps, interrupts and debug instruction boundaries. The unit bench drives CSR/PMP, device and fabric boundaries directly, including held responses and rejected DMA descriptors. The SoC bench runs the actual supplied firmware, predicts timer state and captured MMIO results independently, compares retirement/CSR state, checks DMA payloads against architectural source bytes, and accounts for every accepted MMIO operation and console byte.

The SoC workload proves its declared bare-metal path: DMA copies eight bytes, U code's GPIO store faults without a device effect, allowed shared memory remains usable, U ECALL returns to M firmware, WFI actually sleeps, a timer handler runs, the console emits `BOK\n`, and boundary halt/step/resume preserves architectural checking. It does not establish an RTOS port, physical timing, CDC/RDC closure, formal liveness proof or exhaustive verification coverage. Stable scenario IDs and executed evidence are recorded separately from these remaining graduation gates.
