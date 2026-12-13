# CPU24 verification plan

The baseline for this independent branch is CPU22. The verification manifest tracks executed evidence separately from source delivery. CPU23 guest and IOMMU integration awaits synchronization.

## Environment and observation

The [test map](verification/tests.md) names each implementation and checker. The original twelve rows below are preserved as the curriculum target. [Validation](validation.md) records the reachable configuration, results and limits for this branch.

A native UVM sequence coordinates mapping, submission, pause, polling and interrupt enables on the matrix engine. A passive monitor publishes command and DMA handshakes through an analysis port. The subscriber matches the ordered queue, context, generation, tag, mapped page, result words and outstanding replies. A second check reads the native Verilator coverage database. Typed sideband ports are driven directly. A RAL model would require a memory-mapped register interface.

SystemVerilog benches check the whole cluster, firmware, processor retirement, coherent outputs, power control, context images, reset and fault boundaries. The DMA model delays admission and response independently. A separate numerical model reconstructs row-by-column dot products for each successful prefix. Static elaboration and bounded SAT checks cover distinct clock, reset and queue obligations. The [hardware contract](contract.md) defines the scheduling and visibility assumptions.

## Stage scenarios

| ID | Requirement and stimulus | Independent checker / assertion or formal obligation | Functional coverage and closure evidence |
|---|---|---|---|
| CPU24-V001 | Migrate workloads with dirty scalar, FP, vector and control state between compatible core types. | Architectural snapshot/retirement model checks full state continuity and numerical equivalence. | Both directions × scalar/FP/vector active × nonzero vstart where supported × interrupt coincidence. |
| CPU24-V002 | Request migration to cores with incompatible ISA, VLEN, ELEN or required privilege features. | Capability/policy oracle rejects or pins the task before execution; no truncated state transfer. | Each incompatibility independently × live vector state × affinity change × capability enumeration. |
| CPU24-V003 | Run mixed-core atomics, locks and vector/scalar memory traffic. | Inherited coherence/RVWMO oracle checks one coherent order and legal atomic outcomes independent of core speed. | Core type pair × SMT sibling × shared/false-shared line × VM context. |
| CPU24-V004 | Request power-down with dirty caches, outstanding probes, DMA and pending interrupts. | Quiescence property requires resolved/retained work before isolation and acknowledgement; no live transaction is abandoned. | Every power-state transition × resource busy mask × interrupt arrival × wakeup. |
| CPU24-V005 | Vary modeled clock enables and reset ordering across island interfaces. | Handshake-stability assertions and separate CDC/RDC obligations check crossings; simulation results do not stand in for static crossing proof. | Source/destination stopped/running × reset order × boundary FIFO near full. |
| CPU24-V006 | Run all supported matrix numeric formats on corner values and random tiles. | Independent arithmetic model checks exact integer overflow or specified FP rounding/NaN/subnormal/accumulation semantics. | Format × sign/extreme/zero × overflow/underflow × accumulation length. |
| CPU24-V007 | Issue zero, tiny, odd and maximum shapes with nonunit strides and partial tiles. | Descriptor/reference model verifies dimension bounds, address overflow, edge masking and exact output extent. | Dimension boundary × tile remainder × stride/alignment × address wrap negative case. |
| CPU24-V008 | Use overlapping buffers, scratchpad bank conflicts and concurrent context queues. | Declared aliasing policy is enforced; per-context scratchpad/accumulator model prevents cross-command contamination. | Overlap class × bank collision × context reuse × queued/preempted command. |
| CPU24-V009 | Revoke IOMMU permissions while a matrix DMA is in flight. | DMA ownership oracle checks allowed completion/abort behavior and no write to a newly assigned domain. | Read/write phase × page boundary × revocation timing × context identity. |
| CPU24-V010 | Preempt, fault and reset at every matrix tile/progress boundary. | Progress model checks saved state or defined partial result, exactly one terminal outcome, and safe resume/abort. | Preemption mode × accumulator phase × DMA outstanding × scratchpad retention. |
| CPU24-V011 | Delay result writes and completion interrupts independently. | Ordering checker forbids completion before the defined visible-write point; CPU polling and interrupts observe the same completed descriptor. | Last write delay × interrupt/poll path × cache state × reordered channel response. |
| CPU24-V012 | Mutate capability matching, quiescence, numeric rounding and completion ordering. | Migration, power, arithmetic and visibility checkers each catch their target mutant. | All mutations detected; small/large workload ablations include packing and DMA overhead. |

## Closure and evidence

The [requirement manifest](verification/requirements.json) links the exercised cells to the [archived results](verification/results.json). Each checked row is scoped to this implementation. The goal of V009 on this branch is generation-safe revocation at the actual accelerator mapping port. The CPU23 guest IOMMU path remains part of CPU24-G001. Reopen the corresponding rows when the device identity, translation and notification interfaces change.

The [assessment gates](../../docs/assessment.md) still require the inherited campaign on the synchronized machine. Preserve the paired large and compact boot orders, fault and revocation tests, and coherent CPU-to-accelerator check when integrating CPU23.
