# Architectural contracts across the 28 CPUs

## Three kinds of state

Architectural state is the state the ISA promises software: registers, the architectural instruction position, memory effects, and the privileged/vector state introduced at later stages. Microarchitectural state implements that contract: pipeline registers, predictor tables, cache tags, queues, and physical registers. Speculative state is the part whose authority is still conditional on older work and prediction validation.

A correct optimization changes timing and internal organization while preserving permitted architectural observations. The central question for every new structure is: **who owns this state, when does it become authoritative, and how is it reclaimed after a squash or reset?** This question connects the simple multicycle state machine to physical-register lifetime, cache miss tracking, coherence ownership, and chiplet retries.

## Cumulative contracts

| Transition | New freedom | Contract that must remain explicit |
|---|---|---|
| CPU1 → CPU2 | Several instructions overlap | An older fault or redirect prevents younger architectural effects |
| CPU2 → CPU3 | Memory and instruction length become variable | Fetch boundaries, legal encodings, byte masks, and fault attribution |
| CPU3 → CPU4 | Privilege and asynchronous interrupts | Access authorization, CSR semantics, precise trap entry/return |
| CPU4 → CPU5 | 64-bit state and virtual addresses | Translation permissions, fault priority, TLB invalidation, OS interface |
| CPU5 → CPU6 | Multiple observers share memory | Coherence, atomicity, and the selected RISC-V memory model |
| CPU6 → CPU8 | More than one instruction can make progress | In-order architectural completion despite flexible scheduling |
| CPU8 → CPU10 | Tagged and renamed dependencies | Operand identity, register lifetime, checkpoint/recovery ownership |
| CPU10 → CPU11 | Loads may pass unresolved stores | Validate ordering; forward the youngest matching older store by byte |
| CPU11 → CPU14 | Frontend/backend become wider and distributed | Every architectural instruction retains its identity and exception boundary |
| CPU14 → CPU15 | Results and future accesses are predicted | Validate predictions; prevent speculative stores from escaping |
| CPU15 → CPU17 | Vectors and a second hart share resources | Per-hart state, vector restart, fairness, isolation, complete recovery |
| CPU17 → CPU22 | Coherence and memory become distributed | Single-writer ownership, legal ordering, bounded progress under assumptions |
| CPU22 → CPU26 | Guests, devices, tiers, errors, and trust boundaries | Address-space identity, ordering domains, replay, containment, serviceability |
| CPU26 → CPU28 | Research configurations specialize and scale | Existing correctness plus reproducible, workload-specific evidence |

These are learning transitions. A later lab may retain an earlier subsystem as a verified component or simplify a configuration deliberately, but it must document the difference. A narrower experimental core does not silently remove required ISA features from a migration-compatible system.

## ISA baseline and execution environments

The normative baseline is the RISC-V ISA, not the behavior of an unrelated commercial CPU. [The public specification](https://github.com/riscv/riscv-isa-manual/tree/20250508) provides a reproducible release starting point; [the source manifest](../curriculum/sources.json) records the resolved revision used by this curriculum. Newer extension revisions must be introduced as explicit changes with tests.

CPU1 implements the 32-bit integer instruction set in a small teaching execution environment. Misaligned accesses and unsupported encodings terminate through a recorded fault. ECALL and EBREAK also terminate; there is no claim of a complete machine-mode platform. CPU3 adds M and C as specified by that stage. CPU4 introduces real privileged trap handling. CPU5 introduces a defined RV64 supervisor/Sv39 platform and an OS boot goal. Booting an OS is an integration milestone, not a substitute for instruction and permission testing.

Several source adaptations matter:

- Integer division by zero in the RISC-V M extension has specified quotient/remainder results; it is not a precise-exception example. Use illegal instructions or access faults when teaching that recovery case.
- A physical-register free list has to distinguish speculative mappings, committed mappings, and in-flight consumers. Restoring a rename map alone does not prove that reclamation is safe.
- Coherence provides per-location ownership/visibility rules. It does not make all accesses across different addresses sequentially consistent.
- A matching value prediction still requires correct dependency, exception, and memory-order validation.
- Vector register width, element width, vector length, LMUL, and physical execution lanes are different quantities.
- Hart count and core count are different once SMT is introduced.
- Compatibility for task migration includes enabled ISA extensions and vector architectural state, not just XLEN.

See the [memory and recovery companion](memory-and-recovery.md) for worked resource-lifetime examples.

## Verification observation boundaries

The implemented CPU1 trace is a teaching retirement interface, **not an RVFI implementation**. It records order, instruction, PC/next PC, destination write, memory access information, and trap data. Its exact contract is in [cpu01-contract.md](../verification/cpu01-contract.md). Do not connect it to a formal tool that expects RVFI without implementing and checking the required adapter.

Later cores need a versioned trace with hart identity, reset/speculation generation, retirement lane order, privilege/context changes, and vector effects. A micro-op can be useful for debug while still being insufficient as an architectural retirement record. Fusion must reconstruct the original instruction boundaries; vector execution may require element/mask effects or a defined vector-state comparison mechanism.

Memory observers must exist independently of retirement. A core can report the right store while putting the wrong bytes on a bus. A coherence controller can return the right value in one run while violating ownership. A DRAM controller can appear faster only because it breaks a timing constraint. Separate scoreboards check these boundaries.

## Reset, flush, fault, and cancellation

A reset clears a defined domain. A branch flush cancels younger speculative work. A precise exception preserves older committed state and identifies the faulting operation. A transaction cancellation changes which outstanding responses may still arrive. They are related operations, but their domains differ.

Use identifiers that cannot be confused after reuse. For an out-of-order response, `slot=3` is insufficient if slot3 can be freed and reallocated while the old response is in flight. Pair a slot with a generation or enforce a proven drain rule. The same principle applies to physical register tags, MSHRs, translation requests, coherence transactions, and chiplet replay buffers.

Every queue should have explicit allocation, completion, cancellation, and reclamation rules. Assert occupancy bounds and accounting identities. Explain the fairness assumptions behind progress assertions: a target cannot guarantee completion if an unconstrained environment may refuse service forever.

## Measuring a technology change

Keep the workload, memory image, architectural configuration, warm-up, and measurement interval fixed while changing one mechanism. Record retired instructions and cycles together. Then add mechanism-specific quantities: hazard stalls, redirect waste, useful cache misses overlapped, scheduler occupancy, forwarding conflicts, DRAM command counts, and per-hart slowdown.

An IPC gain from a deeper queue does not establish a frequency or energy gain. RTL simulation does not produce routed timing, area, or power. When a lesson asks for synthesis or physical-design evidence, treat that as a separate gate with its own tool and configuration record. Frontier dimensions are hypotheses to explore, not delivered specifications.
