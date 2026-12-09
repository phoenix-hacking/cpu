# CPU15: integrated prediction and runahead foundations

**The scoped second milestone passes local and GitHub qualification. Full CPU15
graduation remains open.** This report records actual production RTL execution and bounded
formal results for source snapshot
[`74f1a234dd30bcc57c7ab5f0c8e46eb2d96f15e3`](https://github.com/phoenix-hacking/cpu/commit/74f1a234dd30bcc57c7ab5f0c8e46eb2d96f15e3).
The source is published on `cpu15-wave2`.

[GitHub Actions 48414450069](https://github.com/phoenix-hacking/cpu/actions/runs/48414450069)
completed successfully with all **13 jobs passing**: eleven native partitions,
the formal campaign and complete archive validation/publication. It published
the four qualified outputs in commit
[`4f3d7555e640d3a2297c72f78c11d07581e15c07`](https://github.com/phoenix-hacking/cpu/commit/4f3d7555e640d3a2297c72f78c11d07581e15c07),
whose sole parent is the tested source snapshot above.

The figures below describe the published hosted cohort. Its 128 source bindings,
native observations and totals exactly match the independently accepted local
cohort. The published archive was also downloaded and independently revalidated.

## What is implemented

The new CPU15 core connects the existing last-value predictor and validation
tracker to real rename, operand delivery, execution, LSQ, retirement and recovery
paths. A predicted operand can reach an actual dependent ALU, branch or load
address before the producer's authoritative memory value returns. A prediction
does not complete the producer, clear its actual busy bit or become its durable
PRF value.

The supported path admits one naturally aligned, cacheable, plain integer `LD`
at the actual ROB head. It uses full 280-bit ownership and supports four- and
six-wide cores. Prediction currently operates in centralized delivery, hart zero
and fixed domain zero. The other declared configurations execute the ordinary
path. New store requests remain blocked until the prediction retires or recovers;
already held transport obligations remain stable. Actual retired loads train
exactly once, with an explicit one-port retirement-prefix policy. Failure causes
inclusive replay and suppresses prediction for the retried instance.

The separate runahead foundation implements checkpoint capture/acknowledgement,
exploration/drain/restore control, tagged poison propagation through a small real
datapath, byte-valid temporary store communication, and reserved trigger/demand
credits. **Those runahead components are not yet connected to architectural
CPU15 runahead execution or a cache/MSHR adapter.** Component pseudo-retirement
and credit observations are not architectural instruction or memory-parallelism
measurements.

The [integration contract](rtl/integrated/README.md),
[integrated program plan](verification/wave2/integrated-testplan.md),
[runahead contract](verification/runahead/contract.md), and
[runahead test plan](verification/runahead/testplan.md) define these boundaries.

## Native qualification

The accepted campaign contains **11 builds, 10 positive executions, six exact
RTL-negative executions, and ten strict production lint configurations**. Each
positive profile runs seeds 1 and 42. Assertions are enabled. Native functional
coverage uses `--coverage-user`; no line/toggle coverage or new full UVM stage
closure is claimed.

| Profile | Declared configuration | Positive runs | Ordinary bins hit/defined | Illegal bins / hits |
|---|---|---:|---:|---:|
| Integrated core | Width 6, 16 ROB entries | 2 | 42/42 | 6/0 |
| Integrated core | Width 4, 16 ROB entries | 2 | 42/42 | 6/0 |
| Runahead foundation | 2 exploration slots, 8-byte words, 2 temporary words | 2 | 606/606 | 4/0 |
| Runahead capacity variation | 4 exploration slots, 4-byte words, 4 temporary words | 2 | 126/126 | 4/0 |
| Inherited core, prediction disabled | Width 6, original 36-case campaign | 2 | 46/46 | 4/0 |

There are no ignored bins. Every expected full bin identity is source-bound in
the [inventory](verification/wave2/coverage-inventory.json), including expanded
array and cross bins. Counts alone do not establish identity or coverage.

### Actual integrated execution

All four integrated runs complete the same ten scenarios. Every run checks
**274 architectural records** and **164 enabled/disabled record comparisons**,
giving 1,096 checked records across the two widths and seeds. The four runs
execute 333,008 independent checks in total.

| Observation | Per integrated run |
|---|---:|
| Admitted predictions / authoritative validations / predicted captures | 6 / 6 / 6 |
| Inclusive prediction replays / suppressed retries | 4 / 4 |
| Actual committed predictor-training events | 32 |
| Core physical writes / coherent stores | 50 / 50 |
| Early ALU issue / result / dependent store-data observations | 3 / 3 / 3 |
| Early branch issue / result / redirect preserving the parent | 1 / 1 / 1 |
| Early dependent AGU / cache acceptances | 2 / 2 |
| Later dependent physical reads before parent retirement | 2 |
| Killed physical responses drained without architectural completion | 1 |
| Dependent memory completion after parent value validation | 1 |

The 7-to-9 mismatch cases execute consumers using 7, then recover and produce
the architectural result from 9. A dependent store cannot expose its invalid
predicted data. The branch case executes its predicted taken path before the
load returns, preserves the older prediction through the younger redirect, then
replays onto the correct fall-through path after value failure.

A real coherent peer also writes an equal parent value. The independent snoop
oracle requires order revocation, blocks commit/training on that same edge, and
requires replay despite value equality. In the address extension a transport
buffer retains a genuine coherent child response. The response drains after
inclusive recovery removes its owner, without an architectural completion or
retirement; a fresh child owner subsequently completes correctly.

The inherited service serializes physical traffic. Accordingly, the dependent
AGU/cache request is observed before parent value validation, while its external
read follows validation and precedes parent retirement. The report does not
claim an external child miss completed ahead of the trigger response.

### Inherited compatibility and runahead components

Prediction-disabled CPU15 completes the unchanged original 36-case acceptance
conditions at both seeds: three workloads, three delivery modes, two steering
policies and two stall profiles. Each seed checks 8,928 architectural records,
504 stores, 900 loads, 900 branches, 276 FP operations and 36 MDU operations.
This adds **17,856 inherited architectural records**. The generated adapter is
checked against the exact original source and transformation; no original
acceptance condition was relaxed. This is a defined inherited-path regression,
not the complete CPU01–CPU14 cumulative suite on CPU15.

The four runahead component executions perform 53,026 checks. Their independent
models check checkpoint image equality, tagged response accounting, unavailable
ancestor propagation, every byte mask for known and poisoned temporary bytes,
overlap/eviction behavior, reservations, cancellation and zero-latency responses.
The eight-byte profile executes 18,621 checks per seed; the four-byte profile
executes 7,892. These component counts are separate from architectural records.

### Deliberate RTL defects

Every negative modifies an actual compiled production expression. Each must
terminate at exactly its independent checker, with a nonzero exit, no positive
completion and no functional-coverage credit.

| Defect | Required independent checker |
|---|---|
| Disconnect the predicted operand offer | `CPU15_W2_PREDICTED_USE_BEFORE_ACTUAL` |
| Remove actual LSQ order revocation | `CPU15_W2_ORDER_COMMIT_GATE` |
| Advance after checkpoint capture without acknowledgement | `CPU15_RA_CHECKPOINT_GATE` |
| Lose a poisoned second operand | `CPU15_RA_POISON` |
| Make an unknown temporary-store byte appear known | `CPU15_RA_TEMP_BYTES` |
| Allocate exploration into reserved credits | `CPU15_RA_RESERVATION` |

All six intended failures were observed. An unrelated failure, build error,
timeout or merely printed checker name would not qualify.

## Reduced actual-RTL formal results

The separate [formal record](verification/formal-wave2/README.md) qualifies the
actual production controller and credit ledger with **three positive cases,
22 named assertions, all 19 cover goals reached, and one exact RTL negative**.

| Case | Reduced parameters | Modeled-state bound | Assertions | Reached covers |
|---|---|---:|---:|---:|
| Controller | 3-bit owner, 4-bit PC, 8-bit image, 2 exploration slots | 14 | 13 | 8 |
| Credit safety | 2-bit owner, 2 exploration slots plus 2 critical reservations | 12 | 6 | 8 |
| Conditional demand service | 3-bit owner, same reservation structure | 12 | 3 | 3 |

The isolated checkpoint-acknowledgement mutant fails only
`formal_checkpoint_gate` at modeled step 5 within its declared bound of 8. Its
retained witness contains actual checkpoint capture followed by advancement
without an accepted acknowledgement.

The service case assumes that every accepted owner returns with consumer
readiness within four subsequent edges. Under that explicit premise, persistent
demand is admitted by the end of cycle four and completes by the end of cycle
eight. This does not prove fairness of a physical memory system, general-width
correctness or unbounded liveness.

## Evidence, preservation and validation controls

The [native certificate](verification/wave2/evidence.json) and
[raw archive](verification/wave2/evidence-run.zip) bind **128 inputs** and retain
105 artifacts: actual executables, build and execution receipts, commands, logs,
exact mutant sources, all native functional counters, lint results and the
embedded formal pair. The ten native databases contain 1,772 counters and
409,846 uncompressed bytes. The published hosted outer archive is 15,431,876 bytes.

The validator reconstructs the accepted record from an extracted archive without
running archived binaries. It independently revalidates the formal contribution
and verifies that the loose formal files match the embedded bytes. It checks
the previous CPU15 wave-one archive and all **6,992 protected CPU14 bindings**.
No qualified CPU14 or wave-one input changed.

Published native certificate SHA-256:
`c7b451c5c5cfcf53448403a46cb0022fa419c9fcf19cea94bfa285946234c877`.
Published outer archive SHA-256:
`56921c85e5ef8abfeb9cd315da15eab798c0686a65f722980f27849225c466fa`.

All **63 qualification-software controls pass**: 26 native-envelope controls,
20 actual outer-archive controls and 17 actual formal-archive controls. These
include altered and rehashed commands, source identities, seeds, outcomes,
counter inventories, mutation bytes and stale formal companions. They earn no
additional RTL or proof credit. Hash bindings establish reproducibility and
consistency, not an external execution attestation.

The [wave-two README](verification/wave2/README.md) gives reproduction commands.
Curriculum metadata/link checking also passes. The original coverage audit
reports **0 checked, 13 open, 0 inapplicable** for full-stage requirements.

## What remains before CPU15 graduation

| Original obligations | Progress in this milestone | Remaining full-stage work |
|---|---|---|
| V001–V003: prediction, confidence and ordering | Real consumers, retired training, value failure, equal-value coherent revocation | Complete consumer-by-validation timing, confidence/policy and store/probe/fence products |
| V004–V007: runahead, poison, temporary stores and progress | Four working components, independent native models, reduced controller/credit proofs | Connect architectural checkpoint/restore, actual exploratory execution, memory adapter and MSHR reservations; execute complete original products |
| V008–V011: coincident recovery, identity lifetime, domain control and reset | Inclusive replay, older prediction surviving a younger branch redirect, a canceled child response, component reset/owner checks | All coincident recovery events, epoch exhaustion, privileged/domain transitions and integrated reset/outstanding-memory combinations |
| V012 and G001: ablations and graduation | Enabled/disabled trace agreement, six actual native negatives, preserved earlier evidence | Four-way baseline/prediction/runahead/combined measurements, full inherited suites, original proof obligations and graduation |

No overall completion percentage is assigned. The project has no weighted
effort breakdown, and completed waves or hit bins are not a processor-completion
percentage. This milestone establishes substantive implementation progress;
it does not certify the requested halfway point or completion of CPU15.
