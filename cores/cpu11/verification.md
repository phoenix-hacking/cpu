# CPU11 verification plan

**Status:** integrated RTL and an executable suite exist. This document preserves the original fourteen requirement groups; current evidence and explicit remaining work are in [verification/requirements.json](verification/requirements.json). [Lesson](README.md). Inherit [CPU10](../cpu10/verification.md) and all CPU6 coherence/RVWMO scenarios. Conservative scheduling remains a required reference configuration.

## Environment

Extend [SV/UVM](../../docs/uvm.md) with LQ/SQ, replay, Store-Set, MSHR, writeback, translation, and coherence monitors. An independent byte-age memory model computes the youngest eligible older producer for every load byte. Keep per-hart architectural checking and the bounded multicore allowed-outcome checker. Predictor state must never serve as the reference for legal load values. Follow [verification policy](../../docs/verification.md).

| ID | Stimulus and required behavior | Checker / assertion or formal obligation | Coverage |
|---|---|---|---|
| CPU11-V001 | Ready independent loads pass older unresolved unrelated stores under blind/predicted policies. | Byte-age oracle validates results and exact later disambiguation; conservative policy produces equivalent architecture. | Policy × unresolved-store count × load hit/miss × address relationship. |
| CPU11-V002 | Older store resolves after younger load and dependent arithmetic execute with stale data. | Violation/recovery ledger requires repair before load retirement and removal of all contaminated descendants. | Detection latency × dependent depth × load completion state × recovery boundary. |
| CPU11-V003 | Several older stores overlap one load; include the word-plus-byte `0x4433aa11` example. | Per-byte youngest-older oracle checks fast forwarding or safe slow/stall path; never select younger-than-load data. | Width pair × overlap mask × producer age × merge/stall policy. |
| CPU11-V004 | Store address/data become ready in both orders; matching load waits for data while unrelated loads proceed. | Independent readiness/forwarding checker prevents use of uninitialized data and unnecessary baseline-required serialization. | Address-first/data-first/same-cycle × alias × source latency. |
| CPU11-V005 | Distinct VAs alias one PA; different PAs share page-offset bits; translation faults race with forwarding. | Physical-address/permission oracle validates final alias decision and precise fault priority. | Virtual/physical alias class × translation timing × access permission. |
| CPU11-V006 | Store-Set learning, merging, reset/aging, PC collisions, alternating producers, and changed dependence patterns. | Predictor-policy model plus exact LSQ checker; wrong predictions affect timing only. | SSIT hit/tag/collision × LFST occupancy × true/false wait × violation. |
| CPU11-V007 | Squash or retire a predicted producer, reuse its SQ slot, then dispatch waiting loads. | Dynamic-generation dependency ledger rejects stale LFST links and guarantees loads can be released safely. | Squash/retire × slot wrap × predictor generation × waiting-load count. |
| CPU11-V008 | Merge multiple loads into one MSHR; squash some waiters, keep others, and reuse returned resources. | MSHR owner/waiter model ensures each surviving request receives its own result once and no stale refill attaches. | Waiter count × killed subset × refill timing × MSHR pressure. |
| CPU11-V009 | Dirty eviction, refill, store drain, and coherence probe contend for one line with blocked writeback. | Authoritative-data and transient-state scoreboard preserves dirty bytes, ownership, and progress dependencies. | Event combination × line state × channel blockage × arbitration. |
| CPU11-V010 | Reorder same-address loads while remote writes/probes make their values observable. | RVWMO/event-graph checker and replay monitor detect forbidden RAR outcomes, not merely store→load violations. | Load order × observed values × probe position × fence variant. |
| CPU11-V011 | Fences, AMOs, LR/SC, and MMIO enter a full speculative LSQ. | Ordering/reservation/device oracle prevents premature visibility and exactly-once side-effect errors. | Memory operation × queue occupancy × speculation state × remote invalidation. |
| CPU11-V012 | Coincide store-address resolution, load return, branch miss, and head fault. | Age/event-priority model chooses a safe recovery boundary; no simultaneous retire escapes a discovered violation. | Recovery causes × detecting ages × completion/retire coincidence. |
| CPU11-V013 | If search filters/banking are enabled, collide hashes, remove one of several contributors, and wrap counters. | Exact shadow search proves filter has no false negatives; false positives only add work. | Filter collision × removal × saturation policy × bank conflict. |
| CPU11-V014 | Reset or full-flush with committed stores, speculative stores, outstanding misses, and replayed loads. | Separate committed obligation ledger from killed speculative state; no wrong-path store drains or committed store vanishes. | Store commit state × MSHR/replay occupancy × reset policy × late response. |

## Adversarial campaign

Randomize address, data, translation, cache, and coherence delays independently. Use tiny alias-rich byte address pools, varied access widths, and small queues to force overlapping masks and age wraparound. Check both full-younger-squash and any optional selective replay; a selective design needs explicit descendant invalidation, not just reissue of the load.

Run conservative, blind, and Store-Set configurations with the same legal program and compare architectural outcomes under the permitted memory model. A predictor accuracy threshold is never a correctness gate. Performance coverage should include false waits and costly missed dependencies separately.

Reduced formal proofs target age comparison, per-byte forwarding priority, no wrong-path visibility, violation-before-retire, MSHR ownership, and no filter false negatives. Progress assumes fair response channels and prevents speculative requests exhausting resources required for their own completion.

Graduate with all mandatory scenarios, inherited suites, negative-checker detection of missed overlap and stale LFST dependency, and [assessment evidence](../../docs/assessment.md). Publish bounds/configurations for any formal result and the [source provenance](../../docs/sources.md); neither final memory equality nor Linux boot proves speculative memory ordering.
