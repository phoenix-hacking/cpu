# CPU15 continuation and recovery qualification

## Acceptance status

The continuation starts from the published architectural-runahead checkpoint `bdd61578650cf9d1ec851f48ab702ef744a40572`. Existing production RTL and previously qualified source inputs remain unchanged. This document records the current qualification and remaining scope; source code alone earns no additional execution credit.

**The integrated recovery matrix has passed source-bound archive revalidation.** The two preserved positive native executions (seeds 1 and 42) each complete all six warm-reset profiles, and the production restore mutation fails its exact independent checker. These are recovered execution records, independently revalidated in the continuation checkout; they are not relabeled as newly executed simulations. The recovered actual-adapter formal sources have been executed again with the pinned tools; bounded safety, cover reachability, the exact negative, archive validation and all six archive controls passed.

The unpublished native explorer supplement from an earlier interrupted workspace is unavailable. Its previously reported checks and coverage are excluded from this report and the completion estimate. Existing wave-one, wave-two and wave-three evidence remains available in this repository.

## Preserved architectural-runahead evidence

The wave-three source-bound certificate covers 165 input files and 119 archived artifacts. It reports twelve builds, sixteen positive executions and four exact negatives, plus six strict lint configurations. Sixteen native databases contain 642 functional counters. The archive preserves the previous wave-two native and formal evidence, and recursively protects 6,992 CPU14 bindings.

| Partition | Configurations and seeds | Observations per execution |
|---|---|---|
| Architectural runahead | Widths 4 and 6, seeds 1 and 42 | Eight cases; 488 architectural records; six checkpoint/restores; ten prefetch admissions; eight accepted fills; two rejected stale fills |
| Inherited disabled path | Width 6, seeds 1 and 42 | 36 cases and 8,928 architectural records |
| Inherited prediction | Widths 4 and 6, seeds 1 and 42 | Ten cases and 274 architectural records |
| Transport guard | Two and six slots, seeds 1 and 42 | 24 finite ownership, capacity, stale-response and reset cases |
| Integrated warm reset | Width 6, seeds 1 and 42 | One EXPLORE cancellation with genuine held prefetch and original trigger; 49 architectural records including restart |

These partitions contain **21,002 architectural record observations in total**; repeated seeds and variants are intentionally counted as observations rather than distinct instructions. Component transactions, pseudo-retirement and proof states are excluded from that total.

The four primary ablations run matching programs under the same trigger-hold policy. For width six, seed one, baseline/prediction/runahead/combined measured 3,935/4,029/4,004/4,113 cycles and 51/54/83/87 physical reads. This is an adverse correctness fixture: the mechanisms preserve architectural results while increasing work. It supplies no general speedup or energy-saving claim.

## New recovery matrix

Accepted results: **2 positive native executions, 1 exact production-mutation negative, 12 total warm-reset profiles, 588 independently checked architectural records, 48 physical/coherent stores and 12 rejected stale duplicates**. Each seed hits all **34 ordinary native functional bins**, with the illegal bin at zero. Across both databases, all 70 raw native counters are retained. The relocated archive check and 23 rehash-consistent archive controls pass. One native binary is executed at each seed across the following six independent cold-initialized profiles. Within each profile, the actual coherent provider is neither reset nor rewritten across its warm reset.

| Profile | Warm-reset edge | Required memory ordering |
|---|---|---|
| ENTRY | Before checkpoint initialization is acknowledged | Original trigger remains outstanding; no exploratory request was accepted |
| Early EXPLORE | First exploration edge | Original trigger remains outstanding; no exploratory request or pseudo instruction was accepted |
| Held EXPLORE | Genuine independent prefetch is buffered | Canceled prefetch drains before restore; original trigger returns afterward |
| Held DRAIN | Explicit disable has reached DRAIN with the prefetch buffered | Warm reset waits for prefetch drainage and later original trigger return |
| RESTORE | Cancellation and explorer drainage have completed | Reset is presented on the actual restoration edge with the original trigger still outstanding |
| DRAIN with trigger return | DRAIN retains a genuine held prefetch | The original trigger physically returns and its pipelined controller notification is accepted before prefetch release |

Each profile then injects a saved genuine pre-reset trigger response while a fresh post-reset physical owner is live. The old response must be discarded without an adapter completion, while the fresh owner remains serviceable and later completes. The fixture pauses the genuine provider response during this separate injection.

Independent retirement, checkpoint, coherent-store and full-owner transport histories remain acceptance boundaries. A state label or imposed reset alone does not earn a case pass; actual drainage, local reset, epoch progression and a correct fresh architectural restart must be observed. The RESTORE-edge case deliberately preserves the controller's already latched cancellation reason; reset completion and drainage are checked separately.

This finite expansion does not cover every memory-population combination, reset with active value prediction, repeated warm epochs in one cold domain, all interrupt/trap/recovery coincidences, or every trigger-return state. The original V004, V008, V009 and V011 products remain open.

## Actual adapter formal scope

The recovered harness targets the unchanged production adapter and its real credit ledger with one data-exploration slot, one reserved normal-service slot and one reserved instruction slot. The full 344-bit owner remains present. The fresh campaign passed thirteen independent interface/history properties and ten production assertions over twelve modeled states. All eight cover goals were reached. Removing the actual production cancellation guard from prefetch-fill eligibility failed exactly `formal_fill_valid` within the ten-state negative bound.

The independently validated [formal certificate](verification/formal-adapter/evidence.json) binds 17 source inputs and 39 archive members. The archive is 584,697 bytes, with SHA-256 `fa097d18a9a317023f4ec5245e0fbc0d20714cf20d02ebeedc5eeabd7b5a0c26`. A relocated archive check and five rehash-consistent corruption controls passed. The controls reject changed bounds, assertion identity, cover witness, mutation and archive membership; they add no RTL proof credit.

The provider is assumed to return only a physically accepted live ID and to preserve a held response. Same-edge responses are allowed. No eventual-service or fairness assumption proves progress. The run starts from quiescent cold reset and uses one engine parent context, nonwrapping serials and a reduced symbolic payload/address/version space. It is not a warm-reset, whole-core, arbitrary-slot, epoch-rollover or coherence proof.

## Historical pre-acceptance estimate and remaining obligations

The numerical baseline below is preserved for comparison. See [current CPU15 status](../../CPU15_STATUS.md) for the continuation estimate after later campaigns are accepted.

The following preliminary engineering estimate applies to the full finite CPU15 implementation and qualification, excluding physical ASIC signoff. It uses work streams rather than counting open scenario rows. The weight is the estimated share of total work; the completion column is judgment about that stream, not observed functional coverage.

| Work stream | Weight | Completion before new tranche | Weighted points |
|---|---:|---:|---:|
| Prediction and real consumer correctness | 20% | 75% | 15.00 |
| Architectural runahead, explorer and temporary stores | 25% | 75% | 18.75 |
| Transport, coherence, reservations and progress | 15% | 65% | 9.75 |
| Recovery, reset and identity lifetime | 20% | 40% | 8.00 |
| Privileged control and domain policy | 5% | 20% | 1.00 |
| Full inherited regression and graduation | 10% | 35% | 3.50 |
| Workload utility and policy sweeps | 5% | 15% | 0.75 |
| **Total** | **100%** | | **56.75** |

Round this to approximately **55–60% complete / 40–45% remaining** before the new tranche is accepted. A reasonable planning range is wider, approximately 30–55% remaining, because unresolved recovery/lifetime interactions can require RTL changes and requalification. The current scoped functional RTL is further along than the complete qualification, roughly 80% implemented, but this narrower percentage does not mean CPU15 is ready to graduate.

The largest remaining obligations are the full reset/trigger/recovery products; both timing orders for every predicted consumer; old-store/probe/fence replay causes; exhaustive explorer poison/temporary-byte cases; bounded progress under a stated provider service contract; real identity rollover and delayed-response handling; privileged disable/domain transitions; the full architectural UVM environment and cumulative inherited regressions; and useful-work/policy-sweep experiments. The original twelve scenario rows and graduation gate remain open.

## Reproduction

Preserved qualification:

```sh
python3 cores/cpu15/verification/wave3/run.py validate
```

Actual adapter proof:

```sh
sh cores/cpu14/verification/formal/bootstrap.sh
YOWASP_CACHE_DIR=/tmp/cpu15-formal-yowasp-cache python3 cores/cpu15/verification/formal-adapter/run.py run
python3 cores/cpu15/verification/formal-adapter/run.py validate
python3 cores/cpu15/verification/formal-adapter/test_archive.py
```

The new native archive binds the exact existing wave-three certificate and archive without re-embedding their unchanged bytes. It therefore requires the matching repository and preserved evidence companions; the validator independently validates those companions before accepting the extracted new results. Native build/run receipts, binaries, logs, coverage and mutated production bytes are retained in the new archive. This is reproducibility evidence, not external cryptographic execution attestation.

The accepted native continuation is reproducible with `make -f cores/cpu15/recovery.mk recovery JOBS=1`. Revalidate the published native results with `python3 cores/cpu15/verification/recovery/run.py validate`; the archive is 3,094,837 bytes with SHA-256 `d592497e25f9f5955341d52cf8b5f124d4f11776e4a32b6f179c34aebeeed540`. The original recovery runner and testplan remain unchanged. Qualification software corruption controls establish validator behavior; they do not add RTL coverage or processor proof credit.
