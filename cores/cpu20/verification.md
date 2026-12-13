# CPU20 verification plan

**Waves 1–3 have executable evidence.** See the [measurements and exclusions](validation.md), [scenario ledger](verification/requirements.json) and [replay checker](verification/run.py). The original requirements below remain the graduation criteria. The [Wave 3 replay](verification/wave3/run3.py) adds directed translation and pointer cases, supervisor code, warm restart, paired inherited workloads and kernel traces. The [G001 checker](graduation/verify.py) adds full-address bank UVM, independent mesh measurements, a bounded retraining proof, 32-hart remapping and two 32-hart kernel entries. The repository also checks the pinned CPU19 record. Graduation covers this finite configuration. General verification closure remains unclaimed.

## Environment and observation

Extend cache, translation, and memory agents with controllable access signatures, memory attributes, page-table updates, and feedback delays. Use a virtual sequence to coordinate software fences, coherence probes, and prefetch traffic.

Keep independent cache-policy, translation-permission, and transaction models. Passive monitors attribute each request to demand, prefetch, runahead, or page walk and retain issue/use/eviction timestamps; the DUT PMU is checked against these observations.

Use [UVM](../../docs/uvm.md) virtual sequences to coordinate independent agents. Passive monitors publish accepted requests, responses, cancellations, architectural events, and errors through analysis ports. Scoreboards identify operations by the full domain/hart/epoch/transaction tuple applicable to this stage, not response arrival order. Reset changes the epoch and resolves outstanding work under the specified reset contract. Protocol monitors check stability under backpressure and exactly one terminal outcome per accepted transaction.

## Stage scenarios

| ID | Requirement and stimulus | Independent checker / assertion or formal obligation | Functional coverage and closure evidence |
|---|---|---|---|
| CPU20-V001 | Execute hand-computed RRIP traces, including all-equal priorities and repeated saturation. | Independent metadata model checks exact insertion/hit/aging/victim rules and valid-way handling. | Every RRPV × hit/miss/invalidate × tie case × empty/full set. |
| CPU20-V002 | Train signature-based insertion across reuse, dead lines, coherence invalidations, and index collisions. | Training oracle updates the originating line signature only for declared eligible outcomes; no speculative double training. | Confidence boundary × reused/dead × signature alias × domain policy. |
| CPU20-V003 | Change cache partitions with active lines and competing harts. | Capacity/QoS model checks legal victim sets and transition policy without losing dirty data. | Quota minimum/maximum × occupancy above/below new quota × dirty victim × active owner. |
| CPU20-V004 | Issue strides near page/address boundaries, with MMIO and permission-restricted regions nearby. | Candidate/address oracle checks overflow and translation/attribute filtering; hints do not raise spurious architectural traps. | Positive/negative/zero stride × overflow × page crossing × normal/device memory. |
| CPU20-V005 | Exercise temporal and irregular predictors with cycles, stale entries, and untrusted addresses. | Bounded-work/permission model limits helper requests and rejects stale domain/version references. | History hit/miss × pointer cycle × budget exhaustion × revoked mapping. |
| CPU20-V006 | Delay, merge, and evict prefetches before and after demand arrival. | Independent timestamps classify useful, late, unused, and pollution events under explicit denominators. | Prefetch/demand order × fill/evict order × merged request × phase change. |
| CPU20-V007 | Saturate speculative requests while demand, page walks, and coherence responses need resources. | Reservation and bounded-service assertions protect mandatory progress; accounting includes canceled and merged requests. | All speculative producers active × MSHR boundary × each mandatory class blocked. |
| CPU20-V008 | Complete an old page walk after SFENCE.VMA and a mapping/permission change. | Generation-aware oracle forbids stale installation and verifies new accesses use new mappings/permissions. | Fence scope × walk level × huge/base page × old response arrival order. |
| CPU20-V009 | Reuse ASIDs and context slots, merge duplicate walks, and split huge-page mappings. | TLB/PWC key model checks context, page size, privilege and generation; merged requester results remain distinct. | ASID reuse × global mapping × page size × duplicate requester cancellation. |
| CPU20-V010 | Attempt speculative access to inaccessible or device mappings while real accesses occur nearby. | Permission and side-effect oracle checks no forbidden device transaction; demand faults retain precise cause/address. | Read/write/execute permission × privilege × prefetch/walk/demand × access type. |
| CPU20-V011 | Reset or disable predictors while lines, training records, and walks remain active. | Reset/disable model preserves committed memory and cancels or drains work without stale training or installation. | Reset phase × outstanding producer × policy enable transition × late response. |
| CPU20-V012 | Mutate RRPV saturation, feedback attribution, demand reservation, and walk generation comparison. | Policy, accounting, progress, and permission checkers independently reject their target mutant. | All mutations detected; ablations have identical architectural outputs and recorded traffic metrics. |

## Closure and evidence

Close policy transition tables, predictor confidence boundaries, phase changes, and translation invalidation races. Require exact monitor-to-PMU accounting and demand-progress assumptions. Record adaptive-policy results separately from functional closure and include adverse workloads.

Every row needs a linked executable sequence/property, deterministic replay seed, observed checker result, and achieved functional bins before promotion. Crosses must include reachable corner combinations rather than only individual coverpoints. Unreachable bins need a reviewed configuration or formal justification. Code coverage supplements these requirements and cannot replace them. Inject the listed checker mutations and demonstrate that the expected monitor or scoreboard fails; an always-green test is insufficient.

Run the supported SystemVerilog/UVM subset on the pinned Verilator toolchain in [the common verification guide](../../docs/verification.md). Formal obligations and CDC/RDC analysis require separate evidence when Verilator cannot establish them; label such results pending. Finish with the [assessment gates](../../docs/assessment.md), cumulative Linux/VM workloads appropriate to this stage, and [source/version records](../../docs/sources.md).
