# CPU24 verification plan

**Status: planned requirements and scenarios. No CPU24 DUT, executable stage suite, coverage result, or proof is claimed by this document.** Inherit every applicable CPU01–CPU23 suite; a changed implementation must re-establish the same contract. Unsupported configuration features are excluded explicitly in the manifest, never silently counted as passes.

## Environment and observation

Compose big/small core agents, scheduler/context-switch control, capability enumeration, power-state control, matrix command/DMA agents and protected memory. Use virtual sequences for migration concurrent with vector work, offload and power transitions.

Independent architectural context snapshots compare migration state. A datatype-specific matrix model checks results and partial progress; descriptor and DMA scoreboards retain guest/device/context identity. UVM RAL covers capability, queue, power and completion registers.

Use [UVM](../../docs/uvm.md) virtual sequences to coordinate independent agents. Passive monitors publish accepted requests, responses, cancellations, architectural events, and errors through analysis ports. Scoreboards identify operations by the full domain/hart/epoch/transaction tuple applicable to this stage, not response arrival order. Reset changes the epoch and resolves outstanding work under the specified reset contract. Protocol monitors check stability under backpressure and exactly one terminal outcome per accepted transaction.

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

Close migration compatibility and full-state crosses, matrix arithmetic/shape boundaries, DMA revocation, partial progress and completion visibility. Attach CDC/RDC evidence separately. Report each power/numeric contract explicitly; no physical-power or standard-extension compliance follows from a behavioral model.

Every row needs a linked executable sequence/property, deterministic replay seed, observed checker result, and achieved functional bins before promotion. Crosses must include reachable corner combinations rather than only individual coverpoints. Unreachable bins need a reviewed configuration or formal justification. Code coverage supplements these requirements and cannot replace them. Inject the listed checker mutations and demonstrate that the expected monitor or scoreboard fails; an always-green test is insufficient.

Run the supported SystemVerilog/UVM subset on the pinned Verilator toolchain in [the common verification guide](../../docs/verification.md). Formal obligations and CDC/RDC analysis require separate evidence when Verilator cannot establish them; label such results pending. Finish with the [assessment gates](../../docs/assessment.md), cumulative Linux/VM workloads appropriate to this stage, and [source/version records](../../docs/sources.md).
