# CPU15 requirement and evidence audit

Audit baseline: `bdd6157`, 2026-12-10. This document is additive. The original
CPU15 requirement register, verification plan, lesson, wave manifests and their
source-bound evidence are preserved. This audit does not itself close a
requirement or change the supported architecture.

## Acceptance boundary

The curriculum's CPU15 row names value prediction, confidence, prediction
identity/version, validation and selective replay, runahead checkpoints, poison
propagation and speculative-store suppression (architecture map, page 14).
Its verification row requires wrong-prediction injection, confidence transitions,
dependent replay, runahead entry/exit at every pipeline state, zero visible
runahead stores and cache-side-effect accounting (page 18). Pages 33–35 add
inherited architectural traces and regressions, directed/random/formal checking,
the highest inherited software level, physical measurements, an ablation and a
parameter sweep.

The concrete repository contract is the unchanged
[`verification.md`](../cores/cpu15/verification.md),
[`requirements.json`](../cores/cpu15/verification/requirements.json), and
[`stage-baseline.json`](../cores/cpu15/verification/stage-baseline.json). A
successful additive campaign is evidence for its explicit finite scenarios.
It does not automatically promote the original thirteen requirements.

## Baseline evidence independently revalidated

The following command succeeded against the audit baseline:

```sh
python3 cores/cpu15/verification/wave3/run.py validate
```

It revalidated the chained wave-one, wave-two and wave-three archives. This
reconstructed the existing recorded results; it did not rerun those simulations.

The user requested reuse of completed archived tests rather than repeating
them. Accordingly, unchanged, source-identical components retain their accepted
evidence. New execution is limited to previously missing scenarios or paths
affected by the additive policy/core changes. An inherited evidence map must
explain both the reused results and the specific affected interactions that
need new evidence; it is not a request to rerun every historical suite.

| Evidence | Accepted finite scope | Limits that remain material |
|---|---|---|
| Wave one | Six positive UVM runs, three exact RTL-mutant negatives; standalone PC/domain predictor and full-owner validation/tracker | No fetched core program, real consumer, actual rename restoration or architectural store boundary |
| Wave two | Ten positive runs, six exact RTL-mutant negatives; 4/6-wide real-core prediction, 36-case disabled regression, standalone runahead blocks | One ROB-head scalar LD prediction, centralized delivery, fixed domain; component runahead is not whole-core runahead |
| Wave three | Sixteen positive runs, four exact RTL-mutant negatives; 4/6-wide integrated runahead, inherited prediction and disabled tests, 2/6-slot transport guards, one complete-core warm-reset scenario | Finite bare-machine runahead profile; a restricted explorer; incomplete original state/event products and cumulative regression |
| Formal wave one | Reduced actual predictor/tracker RTL safety and checker-negative records | Bounds, reduced parameters and nonreuse assumptions are part of the claim |
| Formal wave two | Reduced controller, credit-safety and bounded credit-progress cases, plus exact checkpoint-ack mutation | Does not instantiate the core, prove the physical memory provider fair, or prove arbitrary tuple rollover |

The wave-three full-core program contains eight cases in each width/seed run,
including the four mechanism ablations. Each such run records 488 true
architectural records, 427 cross-variant trace comparisons, six runahead
entry/restore pairs, 119 pseudo events, ten prefetch admissions and 134
exploratory responses. These are raw finite-fixture counts, not a workload
performance claim or a complete coverage percentage.

The inherited-prediction partitions preserve ten cases with actual early
ALU/store, branch and address consumers, equal-value coherence revocation and a
canceled delayed child response. The disabled partition preserves 36 CPU14
qualification cases. Neither is synonymous with all CPU01–CPU14 executable
suites or a Linux boot on the changed core.

## Requirement-by-requirement findings

All statuses below refer to the original full-stage obligations at the audit
baseline. A new execution must cite its own current source-bound receipt before
it can add credit.

| ID | Useful accepted evidence | Material residual and a concrete next executable check |
|---|---|---|
| **V001: prediction/consumer product** | W2 ten-case programs, rerun on W3, execute guessed operands in real ALU, branch and child-address paths. Mismatch cancels owners; independent retirement and physical/coherent store models reject wrong architectural state. | Explicitly enumerate correct/wrong × ALU/branch/address/store × actual validation before/after consumer completion. Delay the chosen execution/completion boundary independently of the actual load response. Require accepted issue, result/capture timing, true validation and final ISA/store agreement in each reachable cell. |
| **V002: confidence and replacement** | W1 independent committed-value history checks boundaries, aliases, replacements, domain flush/disable and forbidden training, with a real training-on-squash mutant. W2/W3 establish actual committed training for fixed sixteen-entry, threshold-two integration. | Execute a parameterized core loop through confidence reset, threshold, saturation and mismatch, then collide full PCs at the selected index. Exercise table flush/domain transition through real control. Record actual lookup/admission and committed-training observations, with capacity/threshold sweeps. Component coverage alone does not prove new control wiring. |
| **V003: equality is insufficient** | W2/W3 use a real coherent peer write after equal actual data, including same-edge commit release; correct replay, no commit/training and canceled child response are independently checked. The missing-order-revocation mutant fails the intended gate. | Exercise both equal and unequal data with a real probe, and the applicable fence/replay paths. For this head-only profile an unresolved *older live store after admission* is structurally excluded; prove/check that admission precondition and test refusal before the older store drains. A fence is a serial instruction, not automatically an independent revocation event. Preserve the original broad scenario as open outside this profile. |
| **V004: entry/exit and backpressure** | W2 controller covers state/trigger/backpressure combinations at its component interface. W3 observes a genuine architectural image, acknowledged checkpoint, entry-time and restore-time trigger returns, canceled real transport drainage and restart. | Drive the genuine physical trigger through every reachable integrated controller phase, independently varying request/response stalls; show a saved architectural image is restored exactly and pseudo events never increment true retirement. Distinguish a raw physical return from a controller notification when the wrapper registers that event. |
| **V005: poison dependency product** | W2 poison component covers depth/kind/independent-request products. W3 independent shadow checks fetched poison chains, branch suppression, invalid-address suppression and independent prefetches; an actual first-source poison removal fails `CPU15_W3_POISON`. | Execute the integrated consumer/depth/independence product, including poison present only on source 1, self-XOR with poisoned operands, and a second-source-only RTL mutant. A preserved source-1 component negative is useful but does not qualify the explorer's second operand wiring. |
| **V006: temporary bytes and eviction** | W2 byte-wise component tests enumerate all masks and poison, context separation and eviction. W3 fetched SB/SD and signed/unsigned exploratory loads cover partial/full forwarding, poisoned overwrite and eviction/fallback suppression. Independent physical/coherent models observe zero runahead writes. | Enumerate legal fetched SB/SH/SW/SD masks and alignments, same/partial/nonoverlap loads, known/poisoned data, eviction before/after forwarding, and boundary/cross-word addresses. Arbitrary component byte masks not encodable by an ISA store belong to component coverage; they must not be counted as fetched instructions. |
| **V007: demand progress** | Actual credit ledger has trigger/demand reservations. W2 covers budgets/classes and reduced conditional progress. W3 observes two concurrent exploration owners, genuine reordering and held-request drainage; guard tests reach both declared capacities. | Saturate the actual integrated adapter, hold a prefetch physical offer, offer real critical traffic and release it under a declared finite provider response bound. Check reservation and latency at accepted transport boundaries. Credit admission progress does not prove downstream physical service. Record the bound and assumptions with every claimed progress result. |
| **V008: coincident recovery** | W1 tests tracker-local value/order failures and backpressured oldest replay. W2/W3 preserve an older prediction through a younger real branch redirect, then recover on prediction failure. Runahead controller components cover cancel/warm-reset/trigger interactions. | Enumerate reachable branch/value/trap/interrupt/trigger coincidences at the actual arbitration boundary and check the oldest precise restart. The current core forbids runahead admission while a value prediction is busy and stops value prediction behind the runahead barrier. Thus simultaneous *accepted* runahead and value recovery is not a reachable full-core product in this profile; add exclusion assertions and simultaneous-offer tests instead of fabricating accepted events. Trap/interrupt deferral still needs real integration checks. |
| **V009: identities and rollover** | W1 flips every owner bit and tests live/retired duplicate behavior. W2/W3 track genuine ROB/PRF ownership and late canceled responses. W3 guards test minimum external tag budgets, same-edge returns, stale returns and acknowledged tag recycling. | Add controlled reduced-width token/epoch exhaustion at the actual allocator, with old responses retained and a documented fail-closed/drain rule. The present integrated 64-bit ROB/epoch/sequence counters assert against wrap; a nonwrap assumption is not executed minimum-width rollover. Full 280-bit owner checking does not itself prove that the allocator never reuses a live tuple. |
| **V010: privileged domain policy** | W1 proves finite PC/domain table behavior. W2/W3 prediction uses fixed domain zero; external enable gates new offers/training while outstanding validation persists. | Add fetched privileged CSR read/write/disable/domain transitions and the policy's exact serialization boundary; cross repeated PCs, index collision, enabled/disabled mechanisms and legal/forbidden access classes. Reject S/U writes or trap according to the declared custom CSR contract. A top-level enable input alone is not privileged control. |
| **V011: reset product** | W1 component reset/flush cases, W2 controller reset, W3 transport guard repeated resets and one complete-core warm reset with the real trigger and prefetch still outstanding. The latter includes nonzero FP state, memory preservation and fresh epoch restart. | Exercise repeated complete-core warm resets in normal/entry/explore/drain/restore and prediction waiting/validated/replay phases, with each reachable occupancy. Keep the provider alive across reset requests, retain and deliver old obligations, assert local reset waits for drainage, and reexecute an independent post-reset program. Include the no-outstanding case. Cold reset remains a whole external response-domain reset contract. |
| **V012: ablation and observability** | W3 already runs baseline/value/runahead/both with matching complete architectural traces and genuine mechanism activity. Previous real RTL mutants establish several independent checkers. | Add workload/parameter sweeps and measured useful/late/useless fills, pollution and lead time; connect each classification to actual demand/fill/use/eviction events. Record extra executed instructions, replay work and demand service. Recompute comparison from per-case raw metrics; a received valid fill is not automatically useful. Include an actual missing-validation negative for the final integrated profile. |
| **G001: graduation** | Preserved qualified CPU14 sources and chained CPU15 evidence; defined inherited-disabled and prediction transformations; strict scoped production lint; bounded component proofs. | Map every changed module to inherited obligations. Reuse source-identical archived evidence and execute only affected/new intersections lacking current receipts; document exact adaptations. Resolve the above scenario products, architectural recovery/ownership proof limits, controlled experiments, inherited software evidence and physical evaluation. Report remaining obligations individually. No sum of wave counts or raw test counts establishes graduation. |

## Reachability is a proof obligation

The following restrictions explain some cross-product cells but do not justify
deleting the original contract:

* **One prediction at the actual ROB head.** A still-live older LSQ owner blocks
  positive order validation. Younger ordinary work may execute, but younger
  stores cannot form an irrevocable architectural request while prediction is
  outstanding. An admitted head load cannot also have an unresolved older
  instruction in the ROB.
* **Value prediction and runahead admission are mutually exclusive.**
  `ra_candidate` requires `!value_prediction_busy`; `ra_barrier` inhibits
  prediction. Coincident input requests can be tested even when the architecture
  deliberately never accepts both modes together.
* **The explorer is deliberately restricted.** It reads actual fetched bytes
  but supports a documented integer subset. Unsupported, compressed, FP, atomic,
  CSR and fence encodings stop exploration and are handled by normal retry.
  Permission/MMIO exclusions and stopping behavior need acceptance checks;
  those instructions are not claimed as pseudo-retired.
* **Temporary-store masks are constrained by decoded instructions.** Exhaustive
  standalone masks and exhaustive legal architectural access encodings are two
  different products. Neither should be mislabeled as the other.
* **Finite identities do not wrap by construction.** The baseline asserts on
  token/epoch/sequence exhaustion. An operational nonwrap assumption is a stated
  limit; it does not satisfy the original reduced-counter rollover experiment.

Each proposed exclusion should identify the exact RTL predicate, retain an
assertion or finite proof of that predicate, and run a checker-negative that
would detect admission if the predicate were removed. A hand-written prose
restriction is not proof that a reachable bug cannot enter the excluded state.

## Conservative recovery versus selective replay

There is a real difference between the curriculum's feature map and the first
supported implementation. The map explicitly names selective replay. The
CPU15 lesson says to implement conservative inclusive recovery first and only
later attempt selective dependent replay. The original twelve scenario rows
require correct dependent recovery, but do not individually demand that an
unrelated younger operation survive a value misprediction.

Therefore the current mechanism can legitimately earn evidence for **precise
conservative recovery**: the failed load and every younger owner are canceled,
the committed map is reconstructed, and the retry suppresses the failed
prediction. It cannot be described as selective replay or full transitive
ancestry replay. Demonstrating selective replay would require an independent
dataflow model, preservation of unrelated younger work, and coverage of
transitive ALU, address, control and store dependence. The broad original
curriculum feature remains open until implemented or explicitly respecified;
this audit does not change that requirement.

## How additive evidence should be published

The additive `cores/cpu15/verification/closure/` campaign keeps the preceding
proofs and raw archives intact. Its manifest fixes source order, compile-time
parameters, runtime seeds/cases, exact result fields, expected checker failures
and any native functional-bin identities. Receipts bind the actual source,
pinned tools, binary, command, exit status and raw log. Archive validation
reparses those logs and databases without executing archived programs.

An accepted new partition contributes only its documented observed scenarios.
Original requirement hashes remain frozen; a future stage certificate must map
each original obligation to exact current evidence, justified unreachable cells
and explicit remaining scope. Hash consistency provides reproducibility and
tamper detection for these records, not independent execution attestation.
