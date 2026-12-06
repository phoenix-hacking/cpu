# CPU10 verification plan

**Status:** executable RTL and simulation suites are implemented. The [test mapping](verification/tests.md) and [validation record](validation.md) identify executed evidence; the remaining crosses and formal/graduation obligations below stay open. [Lesson](README.md). Inherit [CPU9](../cpu09/verification.md), replacing data-in-ROB storage checks with explicit PRF ownership while retaining dependency and precise-retirement obligations.

## Environment

Use the shared [SV/UVM](../../docs/uvm.md) framework with monitors for speculative/committed maps, free lists, busy bits, PRF reads/writes, branch allocation logs, and retirement. An independent SV lifetime ledger tracks each physical allocation generation and all protected uses. Reconstruct architectural values through the committed map and compare them to the independently decoded ISA interpreter. Apply [verification policy](../../docs/verification.md).

| ID | Stimulus and required behavior | Checker / assertion or formal obligation | Coverage |
|---|---|---|---|
| CPU10-V001 | Execute repeated `x1` writes mapping p5→p40→p41 with intervening consumers and reversed completion order. | Lifetime oracle retains old values until the overwriter safely commits; sources keep captured version identity. | Mapping depth × consumer age × completion/commit ordering. |
| CPU10-V002 | Rename all intra-bundle RAW/WAW/WAR patterns, including multiple writers and `x0`. | Youngest-older map checker validates source and stale-destination mappings; zero register never allocated. | Bundle lane × alias pattern × destination class × accepted prefix. |
| CPU10-V003 | Exhaust integer or FP free registers while ROB/IQ capacity remains; free and allocate simultaneously. | Conservation checker partitions free/owned/reserved sets, forbids duplicates, and checks atomic reservation. | Namespace × free count 0/1/bundle/full × simultaneous events. |
| CPU10-V004 | Finish ALU/load/FP results with write-port backpressure and busy-table readers in the same cycle. | Data-ready contract requires durable/guaranteed delivery before consumption; stalled writeback retains value and owner. | Producer kind × port conflict × same-cycle consumer × bypass path. |
| CPU10-V005 | Recover a branch after older instructions commit and younger allocations occur. | Surviving speculative map and allocation ledger match independent replay of accepted surviving instructions. | Commit/allocation/redirect coincidence × checkpoint depth × namespace. |
| CPU10-V006 | Allocate a register before a branch, free it by older commit, reallocate it after the branch, then mispredict. | Explicit free-list leak test; restored free/owned sets conserve all registers without naive snapshot loss. | Reused register lineage × branch age × reclaim event order. |
| CPU10-V007 | Nest branch checkpoints, resolve them out of order, and reuse checkpoint slots. | Checkpoint identity and allocation-log ownership proof; inner recovery cannot free surviving outer values. | Depth × resolution order × checkpoint wrap × live allocation count. |
| CPU10-V008 | Fault at ROB head after many younger integer/FP writes and pending store-data operands. | Committed-map restoration and precise-state oracle preserve all committed values and required older memory obligations. | Fault cause × live namespace × pending store state × map divergence. |
| CPU10-V009 | Deliver a squashed producer's late result after its physical index is allocated again. | Generation-aware writeback checker blocks old owner; no busy-bit clear or consumer wake for new owner. | Unit × reuse distance × generation wrap policy × response delay. |
| CPU10-V010 | Keep a noncurrent old physical value live in a delayed consumer/store while newer versions finish. | Reference ledger detects premature release even if generation tags prevent stale wakeup; value bits remain recoverable. | Consumer kind × current/noncurrent mapping × long latency × squash. |
| CPU10-V011 | If move elimination is enabled, alias several architectural names, overwrite each, then rollback. Baseline copying must also pass. | Alias-reference accounting and rollback checker prevent double free/leak; extension remains disabled until proved. | Alias fanout × overwrite order × checkpoint/recovery × integer/FP scope. |
| CPU10-V012 | Reset during rename/commit/writeback and under exhausted free-list conditions. | Defined initial maps/free/busy state and stale-response exclusion; no physical location has two reset owners. | Phase × namespace × occupancy × accepted old response. |

## Adversarial and formal closure

Run tiny PRFs only slightly larger than architectural state so lifetime pressure occurs constantly. Do not conflate “not in the speculative map” with “free.” Use a separate category for permanently reserved zero storage and, if enabled, aliases; conservation assertions must match the actual policy.

Reduced proofs cover rename-prefix atomicity, map/source ordering, free-list uniqueness/conservation, stale-destination release, and recovery allocation logs. Safety must hold with arbitrary delayed writeback; liveness adds explicit response fairness. Model free/allocate/commit/redirect in one step so event-priority assumptions are not hidden between assertions.

Graduate under [assessment](../../docs/assessment.md) with all inherited suites, mandatory baseline bins, and explicit optional-feature status. Checker-negative experiments include premature old-value reuse and a free-list snapshot leak. Record PRF sizes and checkpoint policy in evidence; a run with abundant registers does not validate exhaustion/reclamation. Architectural and historical provenance is in [sources](../../docs/sources.md).
