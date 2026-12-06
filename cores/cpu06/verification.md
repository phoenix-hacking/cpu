# CPU6 verification plan

**Status:** an executable coherent DUT, protocol suite, real two-hart M/S/U
integration workload and UVM environment are implemented. This table remains
the broader graduation plan, not a claim that every cross or formal obligation
is closed. See the [implemented contract](verification/contract.md),
[executable mapping](verification/tests.md) and [recorded campaign](validation.md).
[Lesson](README.md). Inherit [CPU5](../cpu05/verification.md) for each hart and
preserve all single-hart fault/privilege/FP obligations.

## Environment and multicore oracle

The implementation has separate active SV/UVM hart-side traffic agents for
protocol tests and passive monitors for full cores. A central coherence
scoreboard tracks line permissions, authoritative byte values, reservations,
transaction ownership and response identity. Per-hart retirement interpreters
alone cannot verify a weak-memory system. This first fabric serializes all
operations and asserts a matching order at memory retirement; it therefore
implements a stronger SC order. The bounded named litmus table checks executed
SB/MP cases but is not a general RVWMO event-graph solver. Broader relations
and event-graph checking remain graduation work. Shared [UVM](../../docs/uvm.md)
and [verification](../../docs/verification.md) rules apply.

## Current evidence and explicit gaps

The actual instruction workload checks both harts through M/S/U execution,
shared AMO increments, Sv39 user mappings, an MSIP handler, acknowledged remote
`SFENCE.VMA`/`FENCE.I`, and old/new user-code/data signatures. Protocol tests
check dirty intervention, upgrades/replacement, all AMO widths, reservation
conflicts, channel backpressure, ID wrap, DMA firewall, quiesce and downstream
error recovery. UVM adds constrained-random channel/data traffic, passive TLM
observations, functional coverage and stale-value/early-permission checker
mutations. Exact accepted runs and coverage bins belong to the generated
evidence, with missing/unhit goals retained.

No SMP Linux boot, SBI HSM, MESI exclusive state, coherent DMA, general weak
memory closure or formal liveness/permission proof is claimed. The controller
deliberately excludes overlapping transactions, so some concurrent transient
crosses in the plan become future design work rather than reachable bins in
this implementation. Duplicate/late-response adversarial injection and a full
per-hart reset/restart campaign also remain open.

| ID | Stimulus and required behavior | Checker / assertion or formal obligation | Coverage |
|---|---|---|---|
| CPU06-V001 | Read one line from both harts, then request writes from either in all stable states. | Permission scoreboard proves no simultaneous incompatible writer/readers; MSI/MESI transitions match contract. | Initiator × stable state pair × request kind × response ordering. |
| CPU06-V002 | Read a line whose sole dirty owner holds data different from RAM; delay owner data independently of acknowledgments. | Authoritative-value ledger requires newest dirty data, not stale memory; ownership/data completion coupled correctly. | Dirty owner × requester × data/ack order × memory latency. |
| CPU06-V003 | Simultaneous ownership requests, upgrades, and dirty evictions for one line. | Per-line serialization checker, transaction identity, and eventual progress under fair arbitration. | Request-pair type × transient state × arbitration winner × retry. |
| CPU06-V004 | Probe a line during refill, eviction, pending store, and replacement-tag installation. | Transient-state model checks no dropped probe, duplicate owner, or overwritten dirty obligation. | Probe kind × transient phase × dirty/clean × channel blockage. |
| CPU06-V005 | Send duplicate/late responses in negative-agent tests; wrap IDs during legal delayed traffic. | Protocol monitor rejects invalid duplicates and detects stale identity attachment; legal DUT tests preserve interface assumptions. | Channel × ID generation × reuse distance × expected rejection. |
| CPU06-V006 | Compete LR/SC and AMOs from both harts on same/adjacent granules with unrelated traffic. | Reservation and atomic-serialization oracle verifies failure reasons, old values, and successful updates. | Atomic kind × granule overlap × ownership transition × SC outcome. |
| CPU06-V007 | Message-passing, store-buffering, load-buffering, and coherence-order litmus cases with/without fences and aq/rl. | Independent allowed-outcome checker rejects forbidden executions without requiring every allowed outcome to appear. | Litmus × ordering variant × observed outcome × cache initial state. |
| CPU06-V008 | Update PTEs, send IPIs, perform local/remote SFENCE.VMA, wait for acknowledgment, then reuse memory. | Shootdown protocol ledger checks acknowledgment occurs after required remote invalidation and stale walk suppression. | Target hart × ASID/page scope × walk phase × IPI delay. |
| CPU06-V009 | Modify shared executable code and coordinate remote instruction synchronization while the peer fetches/prefetches it. | Per-hart code-version checker prohibits stale execution after acknowledged synchronization. | Writer/executor hart × old representation × fence/IPI timing. |
| CPU06-V010 | Stream coherent DMA, or exercise the documented noncoherent maintenance protocol, against CPU-shared buffers. | Master-aware memory/ownership oracle checks the selected policy and device ordering. | Master × buffer state × direction × maintenance/ownership transfer. |
| CPU06-V011 | Quiesce/reset a supported individual core while it owns dirty lines; cold-reset the system separately. | Dirty-data preservation and domain contract check; unsupported abrupt-reset behavior excluded explicitly. | Reset type × ownership state × pending probe × quiesce phase. |
| CPU06-V012 | Saturate requests, responses, writebacks, and interrupts; boot secondary hart and run synchronized workloads. | Fairness/deadlock monitors plus architectural results; watchdog failures preserve queue dependency traces. | Queue full combinations × arbiter grants × boot stage × sharing pattern. |

## Closure and stress

Randomize data and response channels independently, including dirty-data arrival before and after acknowledgments. Concentrate addresses in a small set to exercise true sharing and same-index replacement, then add disjoint lines to reveal unnecessary serialization. Cross each stable transition with reachable transient probes and backpressure, not just sequential cache accesses.

Prove single-writer/multiple-reader permissions and newest-value transfer on a reduced two-cache/two-line model. Add progress proofs only with explicit fair interconnect/memory assumptions and a clear bound or ranking argument. Checking stable-state letters alone misses lost dirty data and transient deadlocks.

Graduation requires inherited per-hart suites, protocol transition coverage, required litmus checks, remote TLB/instruction synchronization evidence, and [assessment](../../docs/assessment.md). Demonstrate negative-checker detection of early ownership grant and stale dirty-data response. Report SMP Linux as integration evidence separately from coherence/order coverage. Reference [sources](../../docs/sources.md) for the selected ISA and protocol history.
