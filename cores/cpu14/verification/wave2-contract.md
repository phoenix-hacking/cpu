# CPU14 wave-two implementation contract

Wave two integrates the operand and memory resource paths. It is the second of
three engineering milestones. CPU14-V001–V014 and CPU14-G001 retain their original
requirements; complete stage qualification is reserved for wave three.

## Configuration and the architectural comparison

`cpu14_scalable_core` uses the six-lane rename/retirement contract and the retained
CPU14 frontend, CPU13 fusion/opcache, CPU08 arithmetic units, and CPU11 privileged
service/cache. Its reset-stable delivery modes are centralized (`0`), banked (`1`),
and clustered (`2`). Centralized mode admits unrestricted logical PRF reads;
banked mode limits reads at cluster zero; clustered mode additionally places
owners in two clusters and admits explicit remote transfers. All three modes use
the new registered collection/completion path. Their architectural traces must
match; their timing is not asserted to match the immutable wave-one core.

Each producing cluster has separate integer/FP namespaces, four banks by default,
and two read replicas per bank. The effective read limit is one or two reads per
home/namespace/bank/cycle. Every durable write updates both replicas atomically.
The effective completion limit is one or two per cycle; banked/clustered modes
allow at most one write to each home/namespace/bank. Centralized mode does not
impose that bank conflict. Integer x0 is a constant and FP f0 is ordinary storage.
Physical indices are not identities: producer tokens, namespace, home and current
allocation ownership accompany every source/write.

## Collection, placement and readiness promises

Every ROB slot has a token-owned three-source collector. Execution requests and
LSQ operands use these captures, including independently ready store address and
data sources. Retirement/debug snapshots are observation-only PRF reads. Fused
LUI/ADDI members execute through the retained immediate-only pair engine and keep
their separate physical writers and retirement records.

In clustered mode ALU0/MDU/serial belong to cluster zero and ALU1/FP to cluster
one. ALU/control/memory operations choose between clusters at rename. The balance
policy chooses the less occupied unissued cluster, with token parity breaking
ties; the locality policy prefers a nonconstant first source's home. Fixed-unit
operations retain their compatible home. Placement remains fixed for the owner;
held FU requests retain their payload. The fused engine remains shared.

A route is admitted only with actual data from an accepted durable write or a
granted PRF read. It owns an immutable value and a capture deadline. Local and
remote latency are configured independently and are at least one cycle. Each
directed remote link admits one or two sources per cycle; each consumer/source
has one retained route slot. Rotating source priority bounds admission for a
persistently eligible request. A route arrives at its promised capture edge or
reports cancellation when its consumer is killed/replaced. The scheduler may
issue only after the capture is visible. These are deterministic **data-route
promises**. They do not predict unfinished ALU/load completion or an uncertain
cache hit; broader speculative wakeup coverage remains open under CPU14-V006.

## Staged completion and recovery

Eight producer inputs (five ordinary units, memory, two fused members) each have a
two-entry queue. Two additional registered output slots retain complete result
metadata. Producer ingress acknowledges buffering only. A result becomes a ROB
completion, clears destination busy state, writes all replicas and permits bypass
only at its accepted durable output edge. Faults and no-destination operations
still consume completion capacity. Duplicate/stale inputs are consumed without
writing; killed buffered results are discarded. Output-drain backpressure is
explicit through `writeback_enable_i`.

Provisional write arbitration examines registered owners and retained outputs.
The oldest accepted branch redirect competes by age with an LSQ replay; retiring
fault/serial flush has priority. All same-edge younger writes are filtered before
durable acceptance. A resolving result's raw validity does not depend on the
recovery it causes. Surviving older results retain their obligations.

## Bounded memory resources

`cpu14_memory_pipeline` has physically compact token-owned LSQ slots, explicit
selected AGU mux/adder lanes, separate store-data capture lanes, and a bounded
translation FIFO. Defaults are 8 LSQ slots, 2 AGUs, 1 store-data lane and 4 queued
translation requests. Global serial barriers remain visible even though the
local LSQ contains only memory owners. Admission preserves global age order;
backpressure cannot hide an older store from a younger admitted load.

The inherited service still has **one MMU request/response port and one lower
physical transport**. The cache's line and MSHR capacities remain real parameters
(defaults 8/4). More AGUs do not imply more translation or memory transactions per
cycle. Partial byte forwarding, store violation replay, permission faults, snoop
ordering and head-authorized store visibility retain their ownership contracts.
A store may send its irreversible write only when its ROB owner is the head; the
physical write precedes its completion/retirement and is not gated by
`commit_ready_i`. This is the inherited non-speculative store authorization rule.
Accepted killed requests drain their transport obligations with stale responses
rejected. Registered ROB liveness feeds the replay search without a combinational
recovery mask.

The focused reset/stale-response test uses a different new token. Joint core and
service reset clears internal ownership; warm reset with reused token IDs and
surviving external transactions requires the wave-three reset/quiesce qualification.

## Evidence boundary

The declared wave-two manifest binds all RTL, independent SV checkers, stimulus,
contracts, driver and acceptance fixtures to their contents. Actual compiler,
lint and simulation execution receipts accompany the certificate. Positive
markers require exact inventory/minimum observations; checker negatives require
the exact intended fatal. Metadata fixtures are separate from hardware evidence.
No CPU1–CPU13 or wave-one evidence-bound source is modified by this integration.
