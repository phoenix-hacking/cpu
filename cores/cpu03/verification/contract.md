# CPU3 executable architecture and ownership contract

CPU3 implements a five-stage in-order RV32IMC processor with local Zifencei synchronization, separate blocking instruction/data caches, and explicit cacheable/device attributes. It derives its elastic IF/ID/EX/MEM/WB stages, forwarding and oldest-fault priorities from CPU2; the implementation keeps CPU1/CPU2 sources unchanged. This document specifies implemented behavior. Executed evidence and remaining graduation gates belong in the validation reports and [CPU3 verification plan](../verification.md).

The normative ISA pin is the repository's RISC-V **20250508** source snapshot, not whichever online release is newest. Relevant primary specifications are [M v2.0](https://docs.riscv.org/reference/isa/v20250508/unpriv/m-st-ext.html), [C v2.0](https://docs.riscv.org/reference/isa/v20250508/unpriv/c-st-ext.html), and [Zifencei v2.0](https://docs.riscv.org/reference/isa/v20250508/unpriv/zifencei.html). The curriculum selection comes from row CPU3 in the supplied *Comprehensive Architecture Map for the 28-CPU RISC-V SystemVerilog Curriculum*, with the L1D and scalar/AGU reports supplying the cache/arithmetic teaching progression.

## Modules and parameters

| Module | Responsibility |
|---|---|
| `cpu03_core` | Terminal teaching execution environment; public Harvard word buses and static region attributes |
| `cpu03_system` | Shared CPU3/CPU4 memory system: caches, instruction assembler, permission checks and maintenance coordinator |
| `cpu03_pipeline` | Five elastic stages, base integer execution, M integration, serializing operations and optional precise privileged events |
| `rv32c_decode` | Integer RV32C expansion, reserved/hint classification |
| `rv32m_iterative` | 32-step shift/add multiply and restoring divide/remainder |
| `cpu03_cache` | One-owner direct-mapped cache with four word beats per line |
| `cpu03_pkg` | Access/privilege integration contracts and debug observations |

`RESET_PC` defaults to zero. `ICACHE_LINES` and `DCACHE_LINES` default to 64 each: **1 KiB per cache, direct mapped, 16-byte lines**. Each line has four 32-bit little-endian words. The number of lines must be a power of two of at least two. The line size and associativity are fixed in this milestone. There is no nonblocking miss handling, burst reordering, coherence or virtual-address translation.

`cpu03_core` uses the same named public memory, terminal, counter and retirement ports as CPU2. The only changed type is `debug_o`, now `cpu03_pkg::cpu03_debug_t`. All external requests are aligned 32-bit word transactions; reads have zero data/strobes, and writes use byte strobes. I and D each own at most one external accepted transaction, independently. They can run concurrently, but one channel never overlaps two beats.

`cpu03_system` additionally exposes `ENABLE_PRIV`, `priv_i/priv_o`, and four access-query/result pairs for CPU4. The unprivileged public wrapper ties privilege controls off. This preserves the same pipeline, arithmetic and caches when the CPU4 controller is attached.

## RV32IMC behavior

CPU3 retains all CPU2 integer operations. The eight M operations cover low product, signed/signed high product, signed/unsigned high product, unsigned high product, signed/unsigned quotient and signed/unsigned remainder. The iterative unit accepts operands once, performs 32 steps, and holds its result until the owning EX instruction advances. Divide by zero returns an all-ones quotient and the original dividend as remainder. Signed minimum divided by minus one returns the minimum value and zero remainder. These cases complete normally. Signed division truncates toward zero; a nonzero signed remainder follows the dividend's sign.

An older MEM or WB fault aborts a younger M operation. Reset and abort clear both a partial operation and a completed result awaiting consumption. A new operation cannot reuse the unit until the old owner is gone. The EX operand-retention and MEM-over-WB forwarding rules remain those of CPU2. A matching unavailable MEM load still blocks the consumer.

Integer compressed instruction families are ADDI4SPN, LW, SW, ADDI/NOP, JAL, LI, ADDI16SP, LUI, SRLI, SRAI, ANDI, SUB, XOR, OR, AND, J, BEQZ, BNEZ, SLLI, LWSP, JR, MV, EBREAK, JALR, ADD and SWSP. Standard hints have their no-effect architectural behavior. Reserved zero immediates for ADDI4SPN/ADDI16SP/LUI, LWSP with rd=x0, JR with rs1=x0, RV32 shifts with encoded shamt[5], floating-point forms and RV64-only arithmetic forms are illegal here.

Original instruction bytes and length survive expansion. A compressed retirement reports its original encoding zero extended to 32 bits. Sequential PC and JAL/JALR link values advance by two or four bytes as appropriate. IALIGN is 16; halfword-aligned 32-bit instructions are valid. Odd reset addresses produce the teaching environment's instruction-alignment fault without a bus access. Normal JALR clears bit zero, so its target is halfword aligned.

## Fetch assembly and speculative ownership

The pipeline fetch controller owns complete instructions, while the assembler owns word reads. It first checks a two-byte instruction range and obtains the containing word. For a 32-bit instruction, it checks the entire four-byte range before completing; a halfword-offset instruction obtains its upper half from the next word. The two halves retain one original PC and instruction owner. The second word may come from a different cache line or a different 4 KiB address region; no virtual-memory/page walker is implied.

A failed first-word fetch retires cause 1, original PC, `insn=0` and `tval=PC`. A failed second-word fetch, or denied four-byte range after a permitted first half, retains the original PC, sets `insn=0` and uses `tval=PC+2`. A failure on any beat of a demanded cache line fails that demand; a partial line is never exposed as a successful hit.

The next sequential instruction address is chosen after the complete response reveals its length. The implementation therefore intentionally does not promise CPU2's one-instruction-per-cycle fetch-credit turnover. Returned IF, ID, EX, MEM and WB remain independent elastic stages; an iterative M operation or blocked D miss can coexist with younger buffered instructions and an independent I transaction.

Requests already held valid under backpressure retain their identity across redirects and faults. Their responses drain and are discarded. Both partial instruction halves and completed frontend entries are discarded before a redirect's next instruction is admitted. Terminal retirement may precede `halted_o`; halt waits for killed instruction ownership to drain.

A terminal trap does not implicitly clean dirty data lines. Programs that expose final RAM contents to an external observer execute FENCE or FENCE.I before their terminal ECALL/EBREAK. The regression's normal completion epilogue does this explicitly.

## Cache ownership and errors

A cache accepts one demand in IDLE, saves address/write data/mask/cacheability, and performs tag lookup in the following state. Hits return through a response register. A store hit updates only selected bytes and marks the line dirty. A store miss allocates a complete line, applies the saved byte mask, and marks the installed line dirty.

A miss with a dirty victim copies the victim's **old tag, index and complete data** into dedicated retained registers. The writeback address comes from that saved identity, never the replacement demand. Four acknowledged full-word writes precede refill. No later demand can replace the owner while writeback or refill runs.

If a writeback beat fails, the original valid dirty cache line remains authoritative. Earlier successful beats may already have updated backing RAM; retrying the full line is safe because this path applies only to ordinary cacheable RAM. The demand returns an access error, and the victim remains readable/retryable. The endpoint must suppress effects for the particular write beat it reports as failed.

Refill data accumulates in a private 128-bit buffer. Tags/data/validity are installed together only after the fourth successful response. A refill error leaves the prior cache line intact. If that line was written back successfully, it remains clean; if it never needed writeback, its old clean identity remains valid. No partially received replacement data is searchable.

Demand errors are attributed to the requesting load/store, preserving the original architectural effective byte address in `tval`; dirty writeback failure is not attributed to an invented store instruction. Cache-maintenance writeback errors have an explicit teaching-machine policy: the serializing instruction traps with store-access cause 7 and the failed victim word address. Earlier successful writebacks remain visible and retained dirty state remains available for recovery in CPU4.

## Memory attributes and permission checks

The public CPU3 wrapper defaults to an uncached, nonexecutable device region **0x10000000–0x1fffffff**, selected by `UNCACHED_BASE=0x10000000` and `UNCACHED_MASK=0xf0000000`. Data reads/writes there issue exactly one word transaction with the original byte strobes; they never allocate or prefetch a cache line. Instruction fetch into this region faults before any device bus request. Other addresses are ordinary cacheable RAM from the core's perspective; an external endpoint can still report an access error.

The programmable base/mask must describe regions aligned to at least the 16-byte cache-line size. A platform requiring finer boundaries should use `cpu03_system`'s byte-range attribute interface rather than the simple CPU3 wrapper.

Each `access_t` carries `valid`, effective `addr`, byte `size`, `write` and `execute`. Each `access_result_t` supplies `allow` and `cacheable`. `data_access_o` describes the actual load/store byte range, and permission is checked before **every** demand, including a cache hit. `ifetch_access_o` checks the first half and then the complete four-byte instruction range when applicable. `iline_access_o` and `dline_access_o` describe the aligned 16-byte allocation range. A permitted demand with a denied/uncacheable line range bypasses allocation, so a line fill cannot read unauthorized neighboring storage. The external platform must deny execution on side-effect device regions.

These attribute results are combinational and must stay consistent for an offered demand. CPU4 changes PMP/privilege through serialized architectural events. No virtual aliases are supported. CPU4's DMA/firewall and cached/shared-memory policy are defined in its own platform contract.

## FENCE, FENCE.I and maintenance sequencing

FENCE.I ignores its unused immediate, source and destination fields as the pinned specification requires. Both FENCE and FENCE.I use a deliberately conservative implementation:

1. The serializing instruction occupies EX, discards younger IF/ID state and waits for all older MEM/WB work to finish.
2. The D cache scans every set, writes all dirty lines to their retained original addresses, and invalidates each successfully processed line.
3. Already presented or accepted instruction reads finish, and the assembler's response is discarded by the stopped frontend.
4. After the assembler and I cache are quiescent, the I cache invalidates every line.
5. Maintenance completion releases the serializing instruction to MEM/WB. Its retirement restarts fetching at its architectural successor.

An old I refill can complete during the first part of maintenance, but the I invalidation command cannot be accepted until that refill and its assembled response have drained. Thus an old response cannot reinstall stale code after invalidation. `generation` advances at accepted invalidation; each demand retains `owner_generation`, and an install event exposes the owner for independent monitoring.

This global scan makes synchronization expensive: even clean caches need per-set scan cycles, in addition to pipeline drain/restart. The cost is intentional and measurable. FENCE.I provides local instruction visibility; no multi-hart synchronization or coherence claim is made.

## CPU4 privileged integration

With `ENABLE_PRIV=1`, the same engine recognizes Zicsr, MRET and WFI. Every CSR instruction, MRET and WFI uses the same conservative maintenance barrier before WB. In particular, a PMP write cannot commit while younger accesses survive or dirty data remains under an obsolete permission interpretation. This choice sacrifices performance to keep the initial protection boundary inspectable.

The controller supplies CSR old value and legality for the instruction held at WB. `csr_valid`, address, funct3, source, read suppression and write suppression describe the operation before its edge; `csr_commit` authorizes its single successful architectural effect. CSRRS/CSRRC writes are suppressed by encoded rs1=x0, not by a register's runtime zero value. CSRRW read suppression depends on rd=x0. The engine samples CSR old value into the retirement trace at that same edge. `retire_success` lets the controller update counters at the architectural WB edge.

Synchronous trap detection stops younger execution immediately; WB emits the trap event and redirects to the supplied vector. CPU4 trap retirements use the vector as `next_pc`; CPU3 terminal traps retain the faulting PC. Both retain CPU1/2's `order` convention: successful instructions increment it, traps do not. An interrupt retirement has `insn=0`, a high-bit interrupt cause, the next architectural PC as `pc`, the vector as `next_pc`, and no register/memory effects.

This trace order remains independent of CPU4's software-writable `minstret` CSR and its inhibition controls. Reprogramming an architectural performance counter does not reuse retirement identities.

Enabled interrupts stop and discard IF/ID work, allow the current EX/MEM/WB instructions to resolve, and enter only after instruction ownership drains. Pending enable is checked again at entry. Older synchronous faults have priority. Interrupt/debug requests do not cancel an older accepted store or create a younger store. `trap_valid` and its metadata are sampled by the controller at the entry edge. Physical data-cache contents can survive trap/interrupt entry; permission is rechecked for each later demand.

Boundary debug halt drains execution and speculative fetch before setting `debug_halted`. Resume restarts at `boundary_pc`; step admits one instruction and returns to halt after its architectural event. Interrupt entry is deferred during a step. This is a course-local boundary interface, not the RISC-V external Debug specification. WFI retires, then stops fetch while `sleeping`; `irq_wake` resumes it, and enabled pending interrupts take their normal precise boundary path. The controller defines WFI/MRET privilege legality through explicit response fields.

## Reset, counters and observation

Cold reset clears all pipeline owners, cache valid/dirty bits, maintenance state, iterative arithmetic state and diagnostic counters. Cache data/tag arrays need no reset because validity gates lookup. Reset must cancel both external fabrics together with the core; a platform preserving transactions across core-only reset needs a separate drain/generation protocol. Reset does not undo already completed RAM/device effects.

`cpu03_debug_t.pipe` preserves CPU2's combinational pre-edge observations. Architectural retirement remains registered after the edge. Cache debug exposes accepted demand, lookup hit/miss, current writeback/refill/uncached state, original demand and victim addresses, beat index, and install/invalidate events. Counters distinguish hits, misses, writeback lines, successful refill words and accepted external reads/writes. Multiply wait cycles count an occupied M instruction without a consumable result; `fences` counts successfully retired serialized barriers (including CPU4 CSR/MRET/WFI), not only the FENCE.I opcode.

Cache hits are counted per internal word demand; a split instruction can therefore generate two lookups. Bus byte traffic can be computed from accepted word beats, with write strobes retained for uncached traffic. These counters are observations for experiments, not correctness oracles. The independent byte memory and instruction model remain the authority for architectural values.
