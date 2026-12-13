# CPU20 hardware contract

## Two build boundaries

The [bank](rtl/cpu20_core.sv) is the direct verification boundary. The [system](rtl/cpu20_system.sv) instantiates 16 banks in a 4×4 mesh with 16 SMT2 processors. All source files in [system.f](system.f) live here. The mesh, processors, instruction path and packet identities follow CPU19's finite machine-mode profile. The program uses an immutable 4 KiB ROM at `0x80000000` and coherent data at `0x80001000–0x80001fff`. It exercises loads, stores, fences and AMOADD.D. No operating system is required for these two waves.

A physical line is 16 bytes. Address bits 7 through 4 select the home. Bits 11 through 8 select one of 16 lines at that home. Each home has four cache ways, a 16-line backing store and independent directory entries for all 16 possible lines. Together the banks provide 1 KiB of cached data over 4 KiB of memory. A step of one **bank tag** is 256 physical bytes. A prediction stays at the same home.

[The directory](rtl/cpu20_home.sv) reserves a line operation by locking the whole home at request acceptance. The bank reads out the previous line and applies any strobes or 64-bit add at that edge. No second architectural access can observe the change before the grant receipt. A dirty private owner must return its copy, which the home checks against the saved previous line. Grants wait for all required replies. A bank replacement writes modified bytes to backing RAM and leaves the directory and private permissions intact. This is a mirror of the latest line at the home. It does not exercise a directory victim protocol. The trusted network must deliver valid messages and stay below the inherited ID exhaustion limits.

## Replacement and ownership

- A demand hit promotes its way to RRPV 0. An ordinary miss inserts at 2. A speculative fill inserts at 3. The lowest eligible invalid index wins. Otherwise the [RRIP selector](rtl/cpu20_rrip.sv) ages eligible ways until at least one reaches 3 and picks the lowest such index. The combinational implementation adds the distance from the current maximum to 3 once.
- [SHiP-like insertion](rtl/cpu20_ship.sv) uses two disjoint eight-entry tables of two-bit saturating counters, initialized to 1. The low three signature bits index a table. A zero counter inserts at 3. Capacity eviction trains the originating eligible demand line once, incrementing for reuse and decrementing for no reuse. A prefetch may displace and retire an eligible line. A prefetched line itself never trains. Invalidations skip training. A colliding insertion sees the pre-update confidence. Disabling SHiP freezes the table and suppresses new eligibility. Existing eligible lines retain their origin until removal.
- The [partition](rtl/cpu20_partition.sv) allocates zero through four ways to group 0 and the balance to group 1. At or above quota only the requester's existing ways can be replaced. Below quota it can take an empty way or reclaim capacity from the other group. At quota zero misses bypass, including writes to backing storage. Existing hits remain valid across changes and never transfer ownership. Quotas limit allocation, not access permission. The system groups harts by their local SMT index and uses the source tile as a signature. A disabled adaptive profile uses unpartitioned SRRIP with all prediction off.
- At the direct port a nonzero mask writes selected bytes. An add requires a full eight-byte mask on the selected half. Invalidations have no write mask. Each synchronous cold reset clears all architectural memory, queues, history, valid bits and counters. Live invalidation or predictor disable preserves committed bytes. Warm restart remains open.

## Request service and prefetching

The bank grants at most one of three continuously available ports each cycle. Demand, page-table and maintenance requests rotate after a grant. The requester holds the request until granted and samples the old bytes on that edge. A continuously offered request receives service within three active cycles. The direct tests drive all three ports. The system connects ordinary memory requests to port 0, handles coherence packets in the existing network and leaves the two auxiliary ports idle. This local bound assumes a single-cycle backing array with dedicated writeback capability. It provides no end-to-end bound through the mesh.

The [manager](rtl/cpu20_prefetch.sv) rotates among enabled offers. The stream engine proposes the next bank line. The [history tables](rtl/cpu20_predict.sv) predict a repeated nonzero signed stride after three observations of one domain/signature, or the most recent successor of a domain/tag. A fourth input accepts one untrusted physical helper hint per cycle at the direct boundary. The mesh enables the three autonomous engines. Only demand reads train histories. A prediction never starts a recursive chain. A rejected offer is dropped. Two dedicated speculative slots hold line identities, producer, domain and version. An idle cycle with speculative service enabled can install one line. A full queue can reject a new candidate on a fill cycle.

The [address check](rtl/cpu20_guard.sv) uses extended arithmetic, rejects wrap and page or home changes, and requires current, readable normal memory. The manager rechecks the slot against the live version, permission and normal-memory bitmaps, producer enable and quota before a fill. Flush or a version transition clears history and discards pending work. Callers must change the version or flush on a context change. These are physical, line-granularity attributes supplied by the caller. The mesh marks only the modeled data page as ordinary RAM. Architectural translation and a shared second-level TLB are Wave 3 work.

## Counter definitions

Counters accumulate modulo 2³². Accesses count non-invalidating mandatory operations. A hit on a prefetched resident consumes the usefulness bit once. In the direct multiport interface this includes non-invalidating mandatory hits from the auxiliary ports. The comparison workloads use only demand reads.

| Counter | Event |
|---|---|
| Issued | A new speculative slot is allocated. Duplicate offers consume no extra slot. |
| Installed | An idle-bank speculative fill enters a way. |
| Late | A demand claims a pending address before fill. Its normal access receives the data. |
| Canceled | A revocation, flush, disable, quota loss, invalidation or auxiliary request retires a slot. |
| Unused | Replacement or invalidation removes a still-prefetched resident. |
| Pollution | A demand misses on a tag displaced by a prefetch since the last reallocation or mandatory access to that tag. This tracks displacement and reuse, without estimating the counterfactual miss rate. |
| Throttled | An eligible, nonduplicate offer sees two busy slots. |

At each edge, cumulative issued equals installed plus late plus canceled plus the pending population. Useful divided by issued is the reported issue accuracy. Unconsumed resident lines can remain at the end of a workload. A miss uses the same cycle budget as a hit here, so hit counts cannot establish a speedup.
