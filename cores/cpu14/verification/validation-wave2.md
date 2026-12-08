# CPU14 wave-two implementation and validation

**Wave-two status: passed and published.** All 22 positive executions and 11 exact checker negatives passed the complete source-bound gate. Six native build tiers and five strict RTL lint profiles passed, with 50 bound inputs and 90 archived execution files. Waves one and two of three are complete; CPU14 remains an in-progress stage with CPU14-V001–V014 and CPU14-G001 open.

The [source/run manifest](wave2-sources.json) declares **22 positive executions, 11 exact checker negatives, six native build tiers, five strict RTL lint profiles and 50 bound inputs**. The [implementation contract](wave2-contract.md) and [observed interfaces](wave2-interface.md) define what those executions mean. The [certificate](evidence/wave2.json) and [execution archive](evidence/wave2-run.zip) are the authoritative published records for the passing gate. The original [verification plan](../verification.md), [requirement ledger](requirements.json) and [three-wave plan](../wave-plan.md) retain full-stage obligations.

## Delivered implementation and its limits

The new `cpu14_scalable_core` connects the banked/replicated PRFs, three-source collectors, explicit operand routes and staged completion to actual execution. Its centralized, banked and two-cluster modes all use registered collection and completion; centralized mode is a comparison mode within this new path, not a claim of timing identity with the preserved wave-one core.

The mode, steering policy, port limits and local/remote latencies are reset-stable configuration. Banked/clustered operation permits one or two reads per home/namespace/bank and at most one write per home/namespace/bank, with an overall one/two-result durable completion limit. Both PRF read replicas receive each accepted write atomically. Integer x0 is constant; FP f0 is ordinary storage. Clustered execution assigns ALU0/MDU/serial to cluster zero and ALU1/FP to cluster one. Ordinary ALU/control/memory owners choose between queue-balance and first-source-locality placement at rename. The immediate-only fused engine remains shared.

A granted read or accepted durable write must supply actual data before a route launches. The route retains an immutable value and promises a configured capture edge, or explicitly cancels when its consumer is killed/replaced. Execution waits until capture is visible. This is an **available-data route promise**. It does not predict unfinished ALU/load completion or uncertain cache-hit latency. The broader speculative readiness obligation in CPU14-V006 remains open.

Eight producer inputs each have a two-entry completion queue, followed by two registered output slots. Accepting producer ingress acknowledges buffering. Only an accepted durable output completes the ROB owner, clears destination busy state and updates/bypasses its PRF value. Faults and no-destination operations still consume completion capacity. Recovery selects the appropriate age cutoff before same-edge durable writes and preserves older surviving results.

The default memory path has eight physically compact LSQ entries, two selected AGU adders, one independent store-data lane and four queued translation requests. Oldest-first admission cannot hide an older ordinary store from an admitted younger load. The inherited service still has **one MMU request/response port and one lower physical transport**; cache line/MSHR capacities are real parameters, defaulting to eight/four. More AGUs increase finite address-preparation capacity without establishing additional translation or physical-memory throughput.

Stores use the inherited **head-authorization rule**. An irreversible write requires its ROB owner to be head with address/data available. Physical transfer precedes completion/retirement and is not gated by `commit_ready_i`. The architectural checker independently decodes the next instruction before authorizing a visible store. This is more precise than treating every physical write as a same-edge retirement event.

Normal recovery retains held translation/cache offers with their original token while dead owners' responses drain or are rejected as stale. Joint reset clears local speculative collection, completion and admission state. The focused memory reset case injects an old response against a **different new token**. It does not establish warm-reset token-reuse safety or preservation of externally accepted coherent obligations outside the reset domain; those remain wave-three work.

## Declared configurations

Native tiers describe compiled hardware; runtime profiles reuse those binaries with reset-stable mode/port/latency inputs. All positive profiles use seeds 1 and 42.

| Native tier | Compiled configuration | Positive runtime profiles |
| --- | --- | --- |
| `core6` | Six rename/retire lanes, ROB16, integer/FP PRF48, four banks, LSQ8/AGU2/store1/translation4, cache8/MSHR4 | One complete 12-case mode/steering/pressure campaign per seed |
| `backend6` | Six lanes, ROB16, integer/FP PRF48, four banks; actual delivery fabric and completion buffer | Centralized, banked, cluster balance and cluster locality |
| `fabric-b1` | Eight consumers, 32 physical indices per namespace, one bank | Centralized and banked |
| `fabric-b4` | Eight consumers, 32 physical indices per namespace, four banks | Clustered narrow and clustered wide |
| `memory-small` | ROB8, LSQ4, two AGUs, one store-data lane, translation depth two | Independent resource/byte-memory campaign |
| `memory-wide` | ROB12, LSQ6, three AGUs, two store-data lanes, translation depth three | The same campaign with different physical capacities |

Backend runtime profiles use read/write/remote limits and local/remote latency of `2/2/2; 1/2` for centralized, `1/1/1; 2/4` for banked and cluster balance, and `2/2/2; 1/3` for cluster locality. Focused fabric profiles cover one/two read and remote ports, including local/remote latency `3/5` in the narrow clustered configuration. The manifest records each exact argument list.

These selected configurations are not a full Cartesian product. Steering labels are inactive in nonclustered core modes. Centralized mode does not impose the bank-read limit, although its registered route latency and durable completion limit still apply. Repeated labels and seeds do not represent distinct architectural states or complete coverage closure.

## Observed execution status

These observations are recorded in the published certificate and actual execution archive. Whole-wave reporting revalidated every run against the complete current source, tool, native-build, binary and log identities.

| Group | Positive / exact-negative executions | Published result |
| --- | ---: | --- |
| Integrated backend | 8 / 6 | All passed / all exact intended failures observed |
| Focused operand fabric | 8 / 2 | All passed / both exact intended failures observed |
| Focused memory pipeline | 4 / 2 | All passed / both exact intended failures observed |
| Actual scalable core | 2 / 1 | Both passed / exact intended failure observed |
| **Complete wave** | **22 / 11** | **Passed; all 33 declared executions accepted** |

### Integrated backend

The eight completed backend runs performed **16,545,555 lifetime/ownership checker calls** and **1,296,116 fabric-monitor checks**. They observed 8,336 allocations, 7,248 retirements, 248 recoveries, 884 killed owners, 202 stale responses, 32 inclusive replays and 40 replay descendants. All accepted prefix widths 0–6 and all six fault lanes were observed in every run.

Each backend run executes three directed recovery-priority cases: both branch-versus-replay age orders and a precise head-fault race. Completion tests distinguish ingress from durable outputs, hold retained offers, cancel killed queued results, check populated completion reset and reject early busy clear. The completed profiles recorded 680 deliberately held writeback cycles and 1,655 held-offer checks in total. Clustered runs additionally require populated remote-route cancellation/reset cases.

Public fabric observations recorded 6,628 actual PRF reads, 9,909 route launches, 6,889 durable destination writes and 13,778 replica writes. Placement checks reconcile accepted allocations with the configured compatible policy. These totals count monitor calls, events and cycles; they are not distinct reachable-state counts, full interaction coverage, IPC or physical implementation measurements.

### Focused operand fabric

The eight completed fabric runs performed **95,114 checks**, with 304 PRF reads, eight bypass launches, 280 arrivals and 24 cancellations. Each run executes seven directed boundary cases covering integer/FP namespace distinction, bank pressure, partial capture with a late durable source, physical-owner reuse, recovery cancellation, consumer reuse and populated reset. Every run observes a partial capture, two reuse cases and two resets.

The independent model retains expected values, replica generations and pending route obligations from public owner/write/transfer interfaces. It checks promised arrival timing, captured identity/value, cancellation, bounded read/remote admission and event-counter reconciliation. No private fabric state is used as the expected-value source.

### Focused memory pipeline

| Physical configuration | Seed | Checker calls | Cycles |
| --- | ---: | ---: | ---: |
| ROB8 / LSQ4 / AGU2 / store1 / translation2 | 1 | 5,857 | 653 |
| ROB8 / LSQ4 / AGU2 / store1 / translation2 | 42 | 5,753 | 640 |
| ROB12 / LSQ6 / AGU3 / store2 / translation3 | 1 | 5,903 | 657 |
| ROB12 / LSQ6 / AGU3 / store2 / translation3 | 42 | 5,799 | 644 |
| **Total** | | **23,312** | **2,594** |

Every memory run independently checks accepted address and store-data identity/value, exact stage-event counter totals and finite-resource pressure. Reverse ROB-slot ordering forces oldest-token admission independently of physical slot index. The translation queue is filled under a blocked service, and its held head remains stable across a squash.

Each run observes both split-store readiness orders, seventeen partial forwarding cases, one full forwarding case, two older-store alias replays, one oldest-reader coherence replay, and a resolving-store translation coincident with an accepted wrong-load return. Further cases check a global serial barrier outside the compact LSQ, non-head store suppression, held killed cache requests, slot reuse, permission faults, sixteen randomized byte overlays and the different-token reset/stale-response boundary.

The memory oracle searches independent byte addresses and dynamic ages for the newest eligible store provider. It does not use the DUT's returned value as its expected value. The focused pipeline bench supplies translation/cache responders; it does not establish independent DTLB-port, LSQ-search, cache-bank or MSHR coverage in the complete hierarchy.

### Actual-core architectural comparison

Both seeds passed three modes × two steering labels × two pressure/timing profiles, for **12 cases per seed and 24 cases total**. Every case ran the same program and inputs for its seed against the independent RV64 interpreter and byte-memory model. The first centralized case supplied a baseline; the remaining eleven compared complete retirement records bit-for-bit against it. Final CSR state matched after normalizing the cycle counter because execution timing differs. Seed 1 and seed 42 use different initial data and memory-response timing; equality is required across modes within each seed.

The program contains dense integer aliases, a memory/dependency loop, fused LUI/ADDI pairs, a cache-resident loop, a taken branch suppressing a younger store, integer/FP same-number namespace traffic, FP loads/stores and moves, a real iterative divide followed by delayed store data and forwarding, and distinct cache-line loads. Fusion and decoded-operation caching were enabled in these wave-two mode comparisons; their disabled-feature ablations remain in the preserved wave-one campaign.

Every case checked **232 retirement records**, including one terminal EBREAK trap. Each passing seed checked 2,784 records, twelve CSR states and eleven baseline comparisons, plus 168 authorized physical stores, 300 load retirements, 300 branch retirements, 60 FP compute/move retirements and twelve divide-class retirements. The two seeds together checked **5,568 records including 24 terminal traps**, or **5,544 non-trap instructions**, with 22 bit-exact baseline comparisons and 24 final CSR checks.

Both seeds observed 51 full-width allocation bursts, 157 full-width retirement bursts and 156 accepted fused requests. Accepted decoded-cache operations were 328 for seed 1 and 303 for seed 42. These are actual boundary observations from the integrated core. They do not imply sustained six-wide decode or issue.

#### Per-case timing and remote traffic

The timing profile lists configured read/write/remote limits together with local/remote route latency. The held profile also applies periodic retirement backpressure. Nonclustered steering labels are repeated controls, as described above. Each full-width burst column gives allocations/retirements for one case and has the same values in both seeds.

| Profile | Mode | Steering label | Cycles, seeds 1 / 42 | Remote routes, seeds 1 / 42 | Full-width alloc / retire per seed |
| --- | --- | --- | ---: | ---: | ---: |
| Open, 2 ports, 1/2 cycles | Centralized | Balance | 912 / 911 | 0 / 0 | 6 / 9 |
| Open, 2 ports, 1/2 cycles | Banked | Balance | 912 / 911 | 0 / 0 | 6 / 9 |
| Open, 2 ports, 1/2 cycles | Clustered | Balance | 984 / 983 | 197 / 197 | 5 / 9 |
| Open, 2 ports, 1/2 cycles | Centralized | Locality | 912 / 911 | 0 / 0 | 6 / 9 |
| Open, 2 ports, 1/2 cycles | Banked | Locality | 912 / 911 | 0 / 0 | 6 / 9 |
| Open, 2 ports, 1/2 cycles | Clustered | Locality | 940 / 939 | 28 / 28 | 5 / 9 |
| Held, 1 port, 2/4 cycles | Centralized | Balance | 1,608 / 1,608 | 0 / 0 | 3 / 17 |
| Held, 1 port, 2/4 cycles | Banked | Balance | 1,608 / 1,608 | 0 / 0 | 3 / 17 |
| Held, 1 port, 2/4 cycles | Clustered | Balance | 1,608 / 1,608 | 201 / 209 | 2 / 18 |
| Held, 1 port, 2/4 cycles | Centralized | Locality | 1,608 / 1,608 | 0 / 0 | 3 / 17 |
| Held, 1 port, 2/4 cycles | Banked | Locality | 1,608 / 1,608 | 0 / 0 | 3 / 17 |
| Held, 1 port, 2/4 cycles | Clustered | Locality | 1,608 / 1,608 | 28 / 28 | 3 / 17 |

All twelve held cases observed a full sixteen-entry ROB and sixteen queued frontend operations at cycle 256 before the first retirement release. Every held case subsequently observed real six-lane allocation and retirement. All clustered cases observed actual remote routes; nonclustered cases observed none.

For this program in the open profile, locality used 28 remote routes per seed versus 197 under balance, with 940/939 cycles versus 984/983. The held cases all took 1,608 cycles despite different route activity because the imposed retirement schedule limits progress. These are observations under the declared workload and jointly selected port/latency/backpressure settings, not isolated hardware speedup estimates or general performance conclusions.

#### Accepted delivery and memory activity

The public-event monitors reconciled the following hardware activity in the actual core:

| Seed | PRF reads | Local routes | Remote routes | Durable destination writes | Replica writes | Route cancellations |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 1,507 | 2,709 | 454 | 2,330 | 4,660 | 10 |
| 42 | 1,507 | 2,701 | 462 | 2,330 | 4,660 | 14 |
| **Total** | **3,014** | **5,410** | **916** | **4,660** | **9,320** | **24** |

| Seed | Accepted AGU addresses | Store-data captures | MMU-service translation acceptances | Cache acceptances | Architectural-head stores |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 494 | 175 | 494 | 301 | 168 |
| 42 | 494 | 175 | 494 | 301 | 168 |
| **Total** | **988** | **350** | **988** | **602** | **336** |

Each seed observed 180 accepted store addresses while that owner's store-data source was not yet ready, directly exercising independent source capture. These observations include speculative owners; they are not additional committed stores. Accepted traffic can exceed architectural instruction counts because speculation does work that is later killed, while full forwarding can avoid a cache request.

Together the core runs performed 676,898 fabric-monitor checks, inspected 3,916 accepted memory-stage events, checked 4,190 accepted execution-cluster matches and verified 2,623 physical bus transactions. Counter reconciliation distinguishes routes, capture, durable completion, replica writes, memory acceptance and retirement rather than treating them as the same event.

## Exact checker negatives

The driver requires each intended failure identifier, a failing exit and absence of the positive completion marker. An arbitrary crash or a different checker failure is not an accepted negative. These are controlled observation perturbations proving the declared checkers detect their targeted errors; they are not an exhaustive RTL mutation campaign.

| Injected observation error | Required identifier | Current observation |
| --- | --- | --- |
| Generated memory address / producer identity | `CPU14_MEMORY_AGU_VALUE` | Observed |
| Forwarded memory value | `CPU14_MEMORY_VALUE` | Observed |
| Focused fabric source value | `CPU14_FABRIC_READ_VALUE` | Observed |
| Focused fabric promised arrival | `CPU14_FABRIC_PROMISE_TIMING` | Observed |
| Physical lifetime | `CPU14_W2_BACKEND_LIFETIME` | Observed |
| Recovery ownership leakage | `CPU14_W2_BACKEND_RECOVERY_LEAK` | Observed |
| Busy clear before durable output | `CPU14_W2_BACKEND_EARLY_BUSY_CLEAR` | Observed |
| Integrated route value | `CPU14_W2_ROUTE_VALUE` | Observed |
| Integrated fabric counter | `CPU14_W2_FABRIC_COUNTER` | Observed |
| Integrated replica write mask | `CPU14_W2_REPLICA_MASK` | Observed |
| Actual-core architectural value | `CPU14_W2_ARCH_MISMATCH` | Observed |

## Lint, provenance and preserved work

All **five strict RTL lint profiles passed** `--lint-only --assert -Wall` without warning waivers: default six-wide core; four-wide/tight PRF-bank-memory resources; six-wide/wider memory resources; and one-bank/four-bank delivery fabric tops. Lint elaboration does not substitute for simulation of the four-wide or wider-memory whole core.

All **six native build tiers passed** using Verilator 5.054 and GNU C++ 14.2.0. Their exact generation/link commands, source/tool/binary identities and compiler logs are retained. The **31 evidence-driver software fixture tests passed**; these check evidence acceptance/rejection and are separate from the 33 hardware executions.

The published certificate binds all 50 inputs, five lint profiles and 33 execution outcomes, with `stage_graduation=open` and `verification_closure=not_claimed`. The execution archive contains **90 files, 155,867 bytes**, with SHA-256 `1bd9308865bd5a6804705aed43a7cf006972551ddc98396d1fde5f07344b9e40`. It preserves the real build receipts/logs, lint evidence and simulation receipts/logs. The published evidence supersedes intermediate development previews.

Preservation checks recomputed every bound file hash in the following earlier certificates and found no changed input:

| Preserved evidence | Bound inputs checked unchanged |
| --- | ---: |
| [CPU12 canonical campaign](../../cpu12/verification/evidence/canonical-campaign.json) | 115 |
| [CPU13 canonical campaign](../../cpu13/verification/evidence/canonical-campaign.json) | 126 |
| [CPU13 graduation](../../cpu13/verification/evidence/graduation.json) | 141 |
| [CPU14 wave one](evidence/wave1.json) | 47 |

These inventories overlap; their counts are not a count of unique repository files. Hash preservation establishes that this integration did not change those bound inputs. It does not claim a fresh rerun of every earlier-stage regression. The original CPU14 verification table/formal/graduation text and all requirement IDs, titles, mandatory interaction products and open statuses were also preserved.

## Reproduction and published gate

Run from the repository root with one native compiler worker:

```sh
python3 tools/cpu14-wave2.py lint
python3 tools/cpu14-wave2.py test --group backend --jobs 1
python3 tools/cpu14-wave2.py test --group operand --jobs 1
python3 tools/cpu14-wave2.py test --group memory --jobs 1
python3 tools/cpu14-wave2.py test --group core --jobs 1
python3 tools/test-cpu14-wave2.py
python3 tools/cpu14-wave2.py wave2 --jobs 1 --publish
python3 tools/cpu14-wave2.py validate
python3 tools/coverage-audit.py --cpu 14 --validate-evidence
```

The grouped runs support incremental review. Whole-wave reporting requires all declared runs, fresh strict lint and matching source/build/log identities. One native worker bounds compiler memory use; concurrent large whole-core builds previously exceeded the development host's capacity. Metadata fixtures, hardware observations and predecessor preservation are separate checks.

## Remaining full-stage obligations

CPU14-V001–V014 and CPU14-G001 remain open after this finite wave-two pass. Wave three must complete the original interaction products across accepted widths, aliases, fault lanes, port capabilities, bank conflicts, captured masks, route timing, producer generations, writeback pressure, replica collisions, steering/skew and memory limiting resources.

The remaining work also includes broader deterministic/speculative wakeup qualification, complete simultaneous miss-merge/store-violation/return/branch/commit priority, full cluster-pair store/coherence behavior, warm reset/quiesce with surviving coherent obligations, and expanded identical-input architectural/allowed-outcome comparisons. All inherited suites, UVM/native coverage, adversarial checker-negative targets and reduced actual-RTL safety/reachability/liveness obligations require their own evidence, bounds and fairness assumptions.

No activity count in this report establishes silicon power, area, achieved frequency, sustained six-IPC execution, ISA certification or an unbounded whole-core proof. Six-wide dispatch/retirement capability and a passing finite mode comparison are narrower, reviewable claims.
