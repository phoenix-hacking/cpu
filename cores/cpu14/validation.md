# CPU14 finite curriculum qualification

> This record describes the earlier implementation. See [independent builds and verification](../../docs/standalone.md) for the current source sets and reruns.

**CPU14 has passed its declared finite stage contract.** All fourteen original CPU14-V001–V014 requirements and CPU14-G001 are checked. Their wording, interaction products and normative verification plan remain preserved. The [graduation certificate](verification/evidence/qualification/graduation.json) and [requirement ledger](verification/requirements.json) are recomputed from actual source-bound archives.

## Delivered implementation

The qualified six-wide core integrates deterministic ALU operand promises, banked and replicated register storage, retained collectors and durable completion, bounded LSQ searches, an exact-access checked DTLB, banked data-cache admission, age-qualified recovery, dispatch/IRQ quiesce, drained warm reset, and provider-coordinated transport-tag recycling. Four runtime profiles preserve architectural behavior across centralized, banked, clustered queue-balance and clustered source-locality delivery. The original wave-one and wave-two implementations remain available.

The [implementation contract](verification/qualification-contract.md), [memory contract](verification/memory-qualification-contract.md), [backend domains](verification/backend-reset-domains.md) and [inherited adapter notes](verification/inherited/README.md) define the exact finite boundary. The downstream MMU and physical transport remain single-request services. A wider internal port quota does not imply multiple external memory transactions per cycle.

## Executed campaigns

| Campaign | Positive executions | Exact checker negatives |
| --- | ---: | ---: |
| wave1 (preserved historical gate) | 18 | 5 |
| wave2 (preserved historical gate) | 22 | 11 |
| wave3 | 26 | 11 |
| backend-reset | 46 | 8 |
| dtlb | 8 | 8 |
| search-isolation | 4 | 1 |
| banked-cache | 12 | 6 |
| bounded-memory | 16 | 2 |
| recovery-composition | 2 | 2 |
| Inherited CPU13 contracts and adapter controls | 2290 | 161 |
| Separate inherited width supplement | 8 | 8 |

The fresh stage total is **2,412 positive executions and 207 exact checker negatives**. The preserved first two waves are shown separately and are not counted again in that total. Formal proof cases and adversarial tests of the evidence tools are also separate.

Every one of the 751 original CPU13 outcome contracts is retained: changed full-core and backend paths execute in all four profiles, while unchanged isolated components execute once. This produces 2,419 canonical outcomes; eight explicit UVM operand-adapter controls and twenty-four SMP/SoC durable-owner, value and early-retirement controls are additional. The separate width supplement uses the original wide-straddle program images with external controls that expose the six-lane retirement boundary. Its sixteen outcomes do not replace canonical executions.

The backend supplement covers all 32 execution-port masks and finite grant ages, prediction enabled and disabled, all legal rename products, partial collectors and physical-generation reuse, every nonempty subset of eight completion producers, selected-unit local/remote chains, actual promise/data-route recovery, occupied resets and real small-tag recycling. The memory supplement covers every vertex of the independent 1/2-search × 1/2-DTLB × 1/2-data-port cube, two seeds per vertex, exact protection failures, split-store byte-age forwarding, pressure, coherence and same-edge recovery.

## Coverage, proof and checker acceptance

Native CPU14 UVM closes **2,434/2,434 ordinary bins**. The unchanged inherited covergroups plus the explicitly separate width supplement close **144/144 ordinary bins in each of four profiles**. Positive illegal-bin hits are zero. Ignored bins remain separate. The compressed native databases retain every original counter, including zero counters, and must reconstruct the original raw database hash.

Primary actual-RTL formal evidence contains **21 safety cases, 122 reached cover goals and three exact checker negatives**: the preserved 17/98/2 component campaign and the 4/24/1 actual-issue supplement. The latter retains states 0–31 and every protected assertion. Auxiliary cursor, invariant and encoding proofs are reported separately; they never inflate primary safety or cover totals. Resource exhaustion has no proof credit. See the [component scope](verification/formal/README.md) and [actual-issue scope](verification/formal-issue/README.md).

The final gate checks current source bytes, exact configuration/seed and original-command inventories, compiler and execution identities, raw build and simulation logs, expected exits, exact negative-checker signatures, complete positive-only native coverage, and proof/trace identities. A passing JSON field alone cannot establish completion. Tests of the evidence boundary deliberately remove runs, duplicate profiles or port configurations, alter commands and sources, omit coverage, tamper with logs, and corrupt proof controls.

## Measured digital-model behavior

The [raw measurement table](verification/evidence/qualification/measurements.json) contains all 72 matched full-core cases: two seeds, three workload variants, three delivery modes, two steering settings and two pressure/latency profiles. Each case checks 248 retirement records: **247 retired instructions and one terminal trap**. IPC uses 247 as its numerator. The table below aggregates identical workload/seed/pressure populations; it is not a silicon frequency or benchmark claim.

| Delivery mode / steering bit | Cases | Instructions | Cycles | Aggregate IPC | Actual PRF reads | Remote launches | Bank waits |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| mode0-policy0 | 12 | 2,964 | 14,557 | 0.203613 | 1,563 | 0 | 0 |
| mode0-policy1 | 12 | 2,964 | 14,557 | 0.203613 | 1,563 | 0 | 0 |
| mode1-policy0 | 12 | 2,964 | 14,557 | 0.203613 | 1,566 | 0 | 151 |
| mode1-policy1 | 12 | 2,964 | 14,557 | 0.203613 | 1,566 | 0 | 151 |
| mode2-policy0 | 12 | 2,964 | 15,900 | 0.186415 | 1,586 | 2,491 | 52 |
| mode2-policy1 | 12 | 2,964 | 15,171 | 0.195373 | 1,543 | 443 | 72 |

Mode 0 is centralized, mode 1 is banked at one home, and mode 2 is clustered. The steering bit selects queue balance or first-source locality only in mode 2. The unrestricted pressure profile uses two read/write/remote ports and local/remote latency 1/2; the constrained profile uses one port and latency 2/4, with actual finite backpressure. Full rows retain workload, seed, timing profile and accepted-event counters so paired comparisons remain inspectable.

Architectural traces, final CSR state and memory bytes must match before a measurement is accepted. Counter checks reconcile physical PRF reads, route launches/cancellations, replica writes and memory-stage handshakes with independent observations. The [annotated recovery trace](teaching-trace.md) explains actual concurrent events and provides a reproducible deliberate failure.

## Reproduce and recheck

A clean checkout can validate the published evidence without installing simulation or formal tools:

```sh
make graduation CPU=14
```

To execute the complete fresh campaign with the pinned dependencies:

```sh
make bootstrap14 CPU=14
make bootstrap14-formal CPU=14
make qualification CPU=14 JOBS=1
```

The full run is substantial. The inherited runner resumes only executions whose exact source, binary, command, outcome and native coverage identities remain valid. Optimized host compilation uses O1 for hot simulator functions and O0 for slow initialization; every affected binary has a distinct checked recipe. Hardware timing, assertions, architectural checks, random seeds and coverage definitions are unchanged by host compiler optimization. CI partitions independent campaigns and reconstructs the aggregate from actual artifacts, then removes build products before the final archive-only gate.

## Scope of completion

This is completion of the declared finite curriculum stage. It does not establish arbitrary capacities or port counts, unbounded whole-core liveness, full ISA certification, physical timing/area/power, CDC/RDC sign-off, or correctness of an unspecified external coherent fabric. The original verification-closure field remains `not_claimed`; graduation has the explicit `declared_finite_stage_contract` scope. Provider reset/epoch promises and fair-service assumptions remain part of the contract.
