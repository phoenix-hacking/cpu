# CPU5 RV64 application-processor contract

CPU5 implements RV64IMAFDC with Zicsr/Zifencei, M/S/U privilege, Sv39 translation and an L2-backed teaching platform. Its [lesson](../README.md) explains why these mechanisms are introduced. Its [validation record](../validation.md) separates executed evidence from the wider graduation requirements. The source architecture map's application-processor stage remains the curriculum target; an executable implementation milestone is not a claim that its entire OS, performance and verification assessment is complete.

The normative baseline remains the repository's RISC-V ISA snapshot **20250508**: [RV64I](https://github.com/riscv/riscv-isa-manual/blob/584390d9d872835b1bc45ab9ea946b56db3ad485/src/rv64.adoc), [A](https://github.com/riscv/riscv-isa-manual/blob/584390d9d872835b1bc45ab9ea946b56db3ad485/src/a-st-ext.adoc), [F](https://github.com/riscv/riscv-isa-manual/blob/584390d9d872835b1bc45ab9ea946b56db3ad485/src/f-st-ext.adoc), [D](https://github.com/riscv/riscv-isa-manual/blob/584390d9d872835b1bc45ab9ea946b56db3ad485/src/d-st-ext.adoc), and [supervisor architecture](https://github.com/riscv/riscv-isa-manual/blob/584390d9d872835b1bc45ab9ea946b56db3ad485/src/supervisor.adoc). The supplied architecture map, address-translation, retirement/recovery, scalar execution, floating-point and memory-consistency reports inform this implementation. Public implementation comparisons in the lesson do not mean their RTL was imported.

## Organization and execution

| Module | Responsibility |
|---|---|
| `cpu05_pkg` | 64-bit architectural, CSR, request, response and retirement types |
| `rv64_execute` | Independently decoded integer/control/M operations and legal word operations |
| `rv64c_decode` | RV64 compressed integer and double-precision load/store expansion |
| `cpu05_fp_pkg`, `cpu05_fp_execute` | Bit-vector F/D arithmetic, conversions, rounding, NaN boxing and flags |
| `cpu05_csr` | Privilege, CSR legality/WARL, counters, delegation, trap entry/return and FP state |
| `cpu05_pmp` | Sixteen-entry byte-range physical permission checking |
| `cpu05_mmu` | Separate I/D TLBs, one Sv39 walker, ASIDs, permission decisions and fenced-walk restart |
| `cpu05_engine` | Serialized instruction ownership, integer/FP state, memory effects and precise retirement |
| `cpu05_core` | Single-issue CPU5 wrapper; ties CPU7 pairing/prediction hooks off |
| `cpu05_l2` | Blocking direct-mapped write-back cache, atomics, reservation and maintenance |
| `cpu05_soc` | Cached RAM, timer/software interrupts, console and interrupt controller |

The engine establishes the wider ISA and privilege contract with **serialized execution**. It does not preserve CPU4's five simultaneously occupied pipeline stages. Integer/M and the educational FP datapath are combinational; fetch, translation, data transactions, execution and commitment advance through explicit states. Each successful instruction produces one retirement event. This gives students a small architectural ownership boundary before CPU7 adds actual two-ALU retirement and prediction. No five-stage RV64 throughput or physical timing claim is made.

GPR x0 always reads zero and discards writes. Loads to x0 still perform the access and may fault. Word operations compute their low 32 bits and sign-extend to XLEN; RV64 shifts and multiply/divide corner cases use the proper width. The machine stores 32 FLEN=64 registers. Binary32 register results are NaN-boxed; raw move/load/store operations preserve the architectural bit rules. FP arithmetic exceptions accrue `fflags`; ordinary IEEE invalid/overflow/divide-by-zero flags do not become processor traps. FS=Off makes FP instructions and FP CSR access illegal.

Misaligned integer/FP loads and stores trap precisely. Instruction alignment is two bytes because C is implemented; a 32-bit instruction may cross an eight-byte fetch word. The original instruction PC and raw halfword encoding remain visible in the trace. Instruction fetches can use a remembered physical word only when the current privilege/translation/permission decision authorizes the demand. A boundary-crossing instruction checks its second portion independently.

## Ready/valid ownership

The unified port has one accepted transaction at a time. The producer holds `valid` and the entire payload stable while `ready=0`; the receiver provides one matching response and retains it under backpressure. Every request carries a 16-bit transaction ID, echoed in the response. A transaction completing with an error still discharges its owner exactly once. The endpoint and caches share cold reset; responses from a previous reset epoch cannot survive into the next one.

`mem_req_t` carries a byte address, 64-bit lane-positioned write data, eight byte strobes, log2 byte size, operation kind, AMO opcode, instruction flag and ID. Ordinary memory responses return the aligned containing eight-byte word; the core applies the byte offset and signed/unsigned load extension. External cache traffic is aligned eight-byte read/write beats. The cache resolves LR, SC and AMO operations internally, so those operation kinds must not escape to the external RAM endpoint.

An accepted store updates the cache's authoritative bytes before architectural commitment, with no younger instruction or interrupt allowed to bypass its completion. External dirty writebacks occur later. The independent physical checker requires their bytes to equal already-retired architectural stores. An error on a miss or writeback becomes the appropriate precise instruction/load/store access fault under the declared execution environment. Dirty victim data remains available on failed maintenance/replacement.

## Retirement trace

`retire_t.valid` marks one architectural event; `order` starts at zero and increases for each successful instruction, synchronous trap or interrupt entry. `order` is separate from software-visible `minstret`, which excludes traps/interrupts and can be written or inhibited. The trace includes PC/next PC, original instruction bits and length, originating privilege, integer/FP destination effects, FP flags and physical memory observations.

| Field or event | Meaning |
|---|---|
| `rd_write`, `rd_data` | Successful non-x0 GPR effect |
| `fp_write`, `fd_data`, `fflags` | FP register result and accrued flags from this instruction |
| `mem_addr` | Translated physical byte address, before aligned-word extraction |
| `mem_rdata` | Raw containing word for load/LR/AMO; zero for ordinary store and SC |
| `mem_wdata`, `mem_mask` | Lane-positioned written bytes; failed SC has zero mask and no write |
| `trap`, `cause`, `tval` | Precise exception or interrupt, full XLEN cause including interrupt bit 63 |
| `interrupt_taken` | Explicit distinction between an interrupt and a synchronous exception |
| Synthetic fetch fault / interrupt | No decoded instruction: `insn=0`, `length=0` |

A trapping instruction writes neither destination nor architectural memory. Interrupts are selected at an architectural boundary after older accepted work is complete. A synchronous instruction failure is resolved before the next boundary can take an interrupt. WFI retires, stops instruction fetching and wakes on an individually enabled pending interrupt; global eligibility determines whether waking also takes a trap.

## Privilege, CSRs and protection

The implemented CSR set is explicit in `cpu05_csr`: machine and supervisor trap/status/enable/delegation state, `satp`, M/S scratch and exception registers, cycle/retirement/time aliases, counter enables/inhibit, FP state, sixteen PMP configurations/addresses and identification registers. Unsupported addresses trap. Encoded privilege and read-only legality are checked before any effect. CSRRW can suppress a read with rd=x0; CSRRS/CSRRC write suppression depends on the encoded source register or immediate, not merely the runtime source value.

Trap entry records the original PC, cause, value, saved privilege and enable state in the selected M or S trap stack. MRET/SRET restore their declared state and target; return instructions are subject to privilege and status restrictions. Vectored trap targets offset interrupts by four times the cause number. The CSR snapshot exposes implemented state to teaching/debug monitors, but does not define an external Debug Specification transport.

Physical addresses have 56 implemented bits. Sixteen PMP entries support OFF, TOR, NA4 and NAPOT. Lowest matching entry wins, the entire byte range must fit, and lock behavior persists until reset. Unlocked M-mode accesses bypass matching R/W/X permission checks; S/U accesses require permission. PMP checks occur for architectural demand and page-table memory accesses before forbidden traffic is issued. Cache residency does not grant permission to a later caller.

## Sv39 and instruction synchronization

Sv39 supports 4 KiB, 2 MiB and 1 GiB leaves with appropriate PPN composition and superpage-alignment checks. Noncanonical virtual addresses, invalid/reserved PTE forms, W-without-R, insufficient R/W/X/U permissions and the selected A/D policy produce the proper page fault. A physical error or PMP denial while reading a PTE produces an access fault. SUM and MXR apply according to access kind and effective privilege; instruction privilege does not borrow MPRV's data-access override.

I/D TLBs each hold eight entries. ASID tags distinguish contexts; global mappings are respected. There is one physical page-table walker. **A/D bits are software-managed:** a missing required A or D bit faults rather than being updated by hardware. This is the declared Svade-style policy and must match guest software configuration.

`SFENCE.VMA` conservatively invalidates all local translations even when software supplies a narrower address/ASID scope. An epoch invalidates an accepted old walk: its external response is drained and its translation is restarted before installation. This permitted broader invalidation trades performance for a clear stale-permission invariant. Writing `satp` is handled conservatively by the engine's serialization/invalidation policy; software still uses the specified synchronization sequence.

`FENCE.I` invalidates remembered instruction words and serializes local execution. CPU5 uses the common L2 for instruction and data physical accesses, so already-completed stores are authoritative there. `FENCE.I` and `SFENCE.VMA` serve different purposes. CPU6 adds software-acknowledged remote coordination; a local instruction fence is never described as a broadcast TLB operation.

## L2, atomics and ordering

The default L2 has 64 direct-mapped lines of 16 bytes, write-back/write-allocate behavior and one outstanding request. A line installs only after both successful eight-byte refill beats. Dirty eviction writes the two beats before replacement; a failed beat preserves the dirty victim. Explicit maintenance reports completion or error and permits a later retry.

The cache implements LR/SC and all nine integer AMOs at W/D widths. The single-hart reservation uses a 16-byte physical invalidation granule and additionally requires SC's exact byte address and width to match the LR. Relevant stores, maintenance and core clear events invalidate it; the conservative engine clears it on every legal CSR, fence and trap/return boundary. SC is allowed to fail; it must never report success without its indivisible store. The core and unit suites include address/width changes and intervening CSR/fence effects. AMO returns the old value and commits the masked new value at one serialization point. W-width return values are sign-extended by the core even for unsigned min/max operations.

This machine deliberately gives completed memory operations a **sequentially consistent order**, stronger than RVWMO requires. That is an implementation choice which the checker verifies; it is not a claim that all future curriculum CPUs may assume SC. Fences and acquire/release bits preserve the required ordering in this serialized machine. Progress of LR/SC under interference and weak-memory execution-graph coverage remain explicit assessment obligations.

## Platform and verification boundary

The platform's source-driven [supervisor firmware](../firmware/) performs the M-to-S ABI handoff, enables Sv39, runs user code, recovers delegated page/protection exceptions, takes a timer interrupt, and emits the checked console result. The agent models RAM separately from architectural expected bytes. Console uses ready/valid **byte transport**, with an 8250-compatible register subset for firmware; it does not implement a serial wire's baud or framing.

The independent core oracle has its own integer/C decoding, byte memory, CSR/privilege/PMP/Sv39 semantics and atomic arithmetic. It never calls RTL execution/translation helpers. Counter reads are checked against independently sampled legal intervals around the instruction's execution boundary; arbitrary DUT read values are not accepted. General FP arithmetic uses the bounded independent [golden corpus](fp-oracle.md), with unknown operations/operands rejected.

The [executable mapping](tests.md) identifies standalone, unit, SoC and real Accellera UVM tests. The current UVM suite uses constrained sequences, drivers, passive transaction/retirement monitors, independent scoreboards, analysis ports, virtual interfaces, assertions and covergroups. Checker negatives deliberately corrupt observations and must fail at their intended IDs. These sensitivity checks do not claim the production RTL contains those faults. A successful test suite is still distinct from Linux boot, ISA certification, formal proof, full planned coverage crosses and synthesis/timing qualification.
