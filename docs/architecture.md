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

The normative baseline is the RISC-V ISA. [The source manifest](../curriculum/sources.json) pins release `20250508` to immutable commit [`584390d9d872835b1bc45ab9ea946b56db3ad485`](https://github.com/riscv/riscv-isa-manual/tree/584390d9d872835b1bc45ab9ea946b56db3ad485). Some lesson links point to newer published chapter pages for convenient reading; those links do not change the machine-readable baseline. Introduce a newer normative revision as an explicit source-pin, contract and test change.

CPU1 implements the 32-bit integer instruction set in a small teaching execution environment. Misaligned accesses and unsupported encodings terminate through a recorded fault. ECALL and EBREAK also terminate; there is no claim of a complete machine-mode platform. CPU3 adds M and C as specified by that stage. CPU4 introduces real privileged trap handling. CPU5 introduces a defined RV64 supervisor/Sv39 platform and an OS boot goal. Booting an OS is an integration milestone, not a substitute for instruction and permission testing.

CPU2 implements the same RV32I and terminal execution-environment contract in an overlapping IF/ID/EX/MEM/WB pipeline with separate instruction/data ports. Each port permits one outstanding response obligation. Forwarding and elastic stage movement change timing while preserving instruction meaning. CPU2 introduces neither a ROB nor dynamic scheduling: instructions advance and retire in order, and an unavailable older load holds its dependents. The implemented interfaces are specified in the [CPU1](../cores/cpu01/verification/contract.md) and [CPU2](../cores/cpu02/verification/contract.md) contracts. The [PDF audit](source-pdf-update.md) confirms that the supplied canonical architecture-map export retains CPU2's pipeline obligations.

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

CPU1 and CPU2 share a teaching retirement interface, **not an RVFI implementation**. It records order, instruction, PC/next PC, destination write, memory access information and trap data. Its architectural fields are defined in [cpu01-contract.md](../cores/cpu01/verification/contract.md); CPU2's [additional contract](../cores/cpu02/verification/contract.md) defines pipeline IDs, transfers, stalls and kill observations. Those debug fields support identity and recovery checks without becoming software-visible state. A tool expecting RVFI requires an implemented and checked adapter.

Later cores need a versioned trace with hart identity, reset/speculation generation, retirement lane order, privilege/context changes, and vector effects. A micro-op can be useful for debug while still being insufficient as an architectural retirement record. Fusion must reconstruct the original instruction boundaries; vector execution may require element/mask effects or a defined vector-state comparison mechanism.

Memory observers must exist independently of retirement. A core can report the right store while putting the wrong bytes on a bus. A coherence controller can return the right value in one run while violating ownership. A DRAM controller can appear faster only because it breaks a timing constraint. Separate scoreboards check these boundaries.

CPU2's UVM scoreboard precomputes authorized data accesses from the independent interpreter and checks the accepted-request boundary. It independently tracks accepted fetch owners through response and IF admission, maintains an immutable fetch image, compares final data-memory bytes and tracks admitted/killed pipeline IDs. These observations complement retirement comparison: a killed instruction may never retire, yet an erroneous store from it would still be externally visible. See [verification.md](verification.md) for the checking contracts and evidence limits.

## Reset, flush, fault, and cancellation

A reset clears a defined domain. A branch flush cancels younger speculative work. A precise exception preserves older committed state and identifies the faulting operation. A transaction cancellation changes which outstanding responses may still arrive. They are related operations, but their domains differ.

CPU1 and CPU2 reset the core and teaching memory fabric together. Their ports have no response-generation field, so they do not support resetting the core while keeping independently surviving fabric work. In CPU2, a redirect cannot withdraw an already presented blocked fetch request. It retains its address until acceptance; its eventual wrong-path response is drained and discarded. A same-edge old response and new request keep distinct ownership. This drain rule differs from the joint reset's cancellation rule.

CPU2 gives an older memory fault priority over a younger EX result or redirect. A store reaches the data port only when its older WB predecessor can complete without a fault. Forwarding chooses the youngest matching older producer, with an unfinished MEM load blocking use of an older WB value. While EX is held, an operand can retain an older WB result that would otherwise disappear when WB drains. These are instruction-age rules, independent of data values happening to agree.

Use identifiers that cannot be confused after reuse. For an out-of-order response, `slot=3` is insufficient if slot3 can be freed and reallocated while the old response is in flight. Pair a slot with a generation or enforce a proven drain rule. The same principle applies to physical register tags, MSHRs, translation requests, coherence transactions, and chiplet replay buffers.

Every queue should have explicit allocation, completion, cancellation, and reclamation rules. Assert occupancy bounds and accounting identities. Explain the fairness assumptions behind progress assertions: a target cannot guarantee completion if an unconstrained environment may refuse service forever.

## Measuring a technology change

Keep the workload, memory image, architectural configuration, warm-up, and measurement interval fixed while changing one mechanism. Record retired instructions and cycles together. Then add mechanism-specific quantities: hazard stalls, redirect waste, useful cache misses overlapped, scheduler occupancy, forwarding conflicts, DRAM command counts, and per-hart slowdown.

An IPC gain from a deeper queue does not establish a frequency or energy gain. RTL simulation does not produce routed timing, area, or power. When a lesson asks for synthesis or physical-design evidence, treat that as a separate gate with its own tool and configuration record. Frontier dimensions are hypotheses to explore, not delivered specifications.
