# Memory, speculation, and recovery

A load changes character throughout this curriculum. In CPU1 it owns the only outstanding memory transaction. By CPU11 it may wait for translation, merge into a cache miss, consume forwarded store bytes, finish before older instructions, and then be replayed. Later it competes with prefetches and other cores. The common design problem is preserving **identity, permission, ownership, and visibility** while increasing concurrency.

This companion turns six supplied reports into design and verification requirements. The [source review ledger](source-read-memory.md) records the complete reading and qualifications. The later mechanisms below are curriculum work; the executable baseline and its verified scope are documented in the [CPU1 contract](../cores/cpu01/verification/contract.md).

## CPU3: a cache miss has a lifetime

Start [CPU3](../cores/cpu03/README.md) with a blocking cache. Explain the tag, valid and dirty bits, the requested byte offset, and who owns a dirty victim while its writeback is pending. A refill must preserve that ownership even when the next request names the evicted line. Teach critical-word-first transfer ordering separately from early restart, which permits a waiting instruction to resume once its requested beat is valid.

When [CPU11](../cores/cpu11/README.md) introduces a nonblocking L1D, an MSHR records an outstanding line transaction and its waiting consumers. Several loads to one line can merge; independent lines need distinct entries. Hit-under-miss permits unrelated hits during a miss; miss-under-miss permits additional outstanding misses. Neither removes limits imposed by refill bandwidth, writeback space, banks, or dependencies. For independent misses with average residence time \(L\), \(M\) entries supply an approximate occupancy bound of \(M/L\) completions per cycle. Measure the actual limit.

A killed load need not cancel an already accepted line transfer. Remove its permission to write a register, retain enough transaction identity to drain the response, and prevent the old response from waking a new occupant of the same slot. This lifetime rule recurs throughout the machine. [Source: L1D](source-read-memory.md#l1d)

## CPU5: translation grants authority

[CPU5](../cores/cpu05/README.md) uses the RISC-V Sv39 page-table format. A TLB caches permissions and mapping context as well as a physical page number. A TLB miss invokes a walk; a page fault reports that the requested access cannot proceed under the selected architectural rules. First implement an uncomplicated walker as the independent SystemVerilog reference, then compare TLB and walk-cache responses against it.

Invalidation is a distributed lifetime problem. Consider a walk started before software revokes a mapping: a late result must not reinstall the obsolete translation after the required fence completes. Define epochs or equivalent cancellation and completion rules. [CPU6](../cores/cpu06/README.md) then adds remote shootdown acknowledgements before software reuses the physical page or address-space identity. Local `SFENCE.VMA` alone supplies no remote acknowledgement.

Page-table reads also need forward progress. If every miss slot is held by a request waiting for translation, a walker that needs one of those slots can deadlock. Reserve an escape resource or establish an allocation order that prevents the cycle. [Source: Translation](source-read-memory.md#translation)

## CPU8–11: completion has to survive retirement

[CPU8](../cores/cpu08/README.md) permits dynamic scheduling while retaining ordered architectural commitment. [CPU9](../cores/cpu09/README.md) makes the reorder buffer explicit; [CPU10](../cores/cpu10/README.md) separates physical values, speculative mappings, and committed mappings. Execution, completion, retirement, and globally visible stores are separate events.

Use one repeated experiment: an old load faults while younger arithmetic completes and a younger store has its address and data ready. Deliver the precise exception when the faulting instruction reaches the architectural boundary. The younger register result must not become committed state, and the younger store must not become visible. A committed store may subsequently drain according to the memory-system contract. In RISC-V, integer divide-by-zero has defined results; use a genuine access fault for this lesson.

Branch recovery can begin at resolution using a checkpoint. Exception recovery must preserve the required older prefix. Restoring a rename map is insufficient if the free list, issue queues, load/store queues, or delayed result buses still refer to the discarded generation. Reusing a ROB index or physical register needs a proof that no surviving consumer, checkpoint, or old producer can use it incorrectly.

In CPU11, forwarding must choose the youngest older store **for each requested byte**. An unresolved older address can force a wait or a later violation and replay. The retirement reference checks final architectural results; a separate memory-order checker evaluates allowed multicore outcomes. [Sources: ROB](source-read-memory.md#rob), [L1D](source-read-memory.md#l1d)

## CPU15: lookahead needs usable addresses

For `B[A[i]]`, fetching the linear index stream can reveal the indirect target early. For a single linked chain, the next pointer remains dependent on returned data. [CPU15](../cores/cpu15/README.md) teaches how runahead executes useful independent work around a blocking miss, propagates invalid values, suppresses architectural stores, and restores its checkpoint. Measure separate independent chains to distinguish available memory parallelism from predictor quality.

Prefetching has several decisions: generate an address, check translation and access eligibility, suppress duplicates, admit the request, choose placement, and train feedback. A correct prediction can still arrive late, evict useful data, or consume a resource needed by demand. Test permission boundaries, page crossings, context changes, bounded dereferencing, and exclusion of side-effecting device regions. Architectural rollback does not establish confidentiality of residual cache or predictor state. [Source: Irregular prefetching](source-read-memory.md#prefetch)

## CPU18–20: manage shared resources together

[CPU18](../cores/cpu18/README.md) adds distributed coherence ownership. [CPU19](../cores/cpu19/README.md) moves transactions through routers and virtual channels. Separate **routing deadlock**, caused by cyclic channel dependencies, from **protocol deadlock**, caused by dependent requests, probes, replies, and endpoint resources. An acyclic route alone cannot prove the whole system progresses. Account for credits, reserved response capacity, endpoint backpressure, and fair arbitration. An adaptive router needs a verified progress mechanism; adding virtual channels does not itself supply a proof. [Source: NoC](source-read-memory.md#noc)

[CPU20](../cores/cpu20/README.md) combines replacement, prefetching, and translation improvements. Keep their controls distinct:

| Decision | Question | First experiment |
|---|---|---|
| Admission | Should incoming data occupy cache space? | Always admit versus weak insertion |
| Replacement | Which eligible resident leaves? | PLRU versus two-bit SRRIP |
| Allocation | Which ways may this context allocate? | Shared versus disjoint way masks |
| Prefetch control | Is additional speculative traffic useful now? | Degree sweep with demand reservations |

Then introduce DRRIP sampling or signature prediction individually. Preserve mandatory directory state when bypassing data. Reserve victims against simultaneous fills, retain dirty ownership, and define behavior when every eligible way is temporarily unavailable. Feed back useful, late, unused, and harmful prefetch outcomes; accuracy alone misses timeliness and contention. A high miss rate does not prove that giving a streaming workload more ways helps. [Source: LLC](source-read-memory.md#llc)

## Verification exercises and CPU27 research

Use SystemVerilog models, UVM sequences, scoreboards, assertions, and coverage at each stage. Cross events that can invalidate the same ownership claim:

| Stage | Required stressful overlap | Invariant |
|---|---|---|
| CPU3/11 | Partial refill, same-line store, eviction | Every returned byte has one valid owner and provenance |
| CPU5/20 | Permission revoke, walk return, ASID reuse | No obsolete translation authorizes a new access |
| CPU8–11 | Older fault, younger branch, late completion | Retirement preserves the legal prefix; stale results cannot revive work |
| CPU15 | Runahead exit, prefetch response, full MSHRs | Speculative work cannot commit or block required demand progress |
| CPU18–20 | Probe, dirty victim, full reply queues | Ownership is conserved and dependencies have a progress path |
| CPU27 | Window wrap, checkpoint restore, early register release | No live reference reaches a reassigned physical value |

[CPU27](../cores/cpu27/README.md) asks whether a larger window actually exposes useful work. Sweep ROB, issue, PRF, LSQ, MSHR, and checkpoint capacities separately, then compare combinations at an explicit hardware budget. Report occupancy, blocking causes, traffic, replay, exposed latency, execution time, and timing feasibility. For network and shared-cache policies, include tail latency and worst-thread slowdown. A lower miss count or larger nominal window earns no performance claim until the surrounding resources and measured workload support it. [Sources: ROB](source-read-memory.md#rob), [L1D](source-read-memory.md#l1d), [LLC](source-read-memory.md#llc)
