# CPU14 wave-three qualification progress

**Finite wave-three qualification tranche: PASS.** The complete declared native gate accepted 26 positive executions and 11 exact checker negatives across seven build tiers, with six warning-fatal full-core lint profiles and 71 bound inputs. The reduced actual-RTL formal gate also passed 17 safety configurations, 98 reachability goals and two exact checker negatives. Waves one and two remain completed milestones; full wave three and CPU14 graduation remain open.

The [native certificate](evidence/wave3.json) and [execution archive](evidence/wave3-run.zip) preserve the actual commands, source/tool identities, logs, run receipts and positive UVM coverage. The [formal certificate](formal/evidence.json) and [formal archive](formal/evidence-run.zip) retain models, proof results and witnesses. Acceptance revalidates these actual bytes and observations; it is not inferred from the presence of tests.

The [implementation contract](wave3-contract.md), [interfaces](wave3-interface.md), [native source/run manifest](wave3-sources.json), [backend domains](wave3-domains-backend.json), and [memory domains](wave3-domains-memory.json) define this tranche. The original verification obligations and requirement wording remain normative. The runner rejects changes to their preserved baseline.

## What changed

The new `cpu14_qualified_core` integrates `cpu14_qualified_backend`, deterministic ALU operand reservations, and a retained transport/reset guard. Separate source files preserve the earlier CPU14 implementations and their certificates. The original six-lane rename and retirement boundary, two integer ALUs, fixed compatible cluster homes, replicated integer/FP register banks, partial operand collection, staged completion, and bounded memory resources remain explicit.

An accepted integer ALU request can reserve a source route before the result exists. The reservation predicts the result/capture edge, not its value. A matching actual result supplies data; missing, faulting, killed, or replaced ownership cancels the promise. Consumers issue only after actual capture. Iterative/serial operations, loads, and unaccepted requests cannot promise unconditional completion. Early operand delivery does not clear register busy, write replicas, or mark ROB completion; those changes require accepted durable writeback.

Quiesce gates both sides of dispatch, including the frontend's interrupt pseudo-operation path, and drains accepted work. Warm reset waits for all eight occupied groups, physical transport, and an explicit external coherent-idle barrier. External tags and transport counters survive local reset. Tag exhaustion closes admission until the provider acknowledges an epoch barrier guaranteeing that no old response or duplicate can recur. A cold reset requires the external providers to share the reset domain.

## Native campaign

The declared inventory has seven native build tiers, 26 positive executions, 11 exact checker negatives, and six strict RTL lint profiles. Successful completion requires the entire inventory, exact build/source/tool identity, positive-only native UVM coverage, no illegal-bin hits, and no missing ordinary bin. Build and test presence alone earns no passing record.

| Tier | Declared finite domain | Independent checks |
| --- | --- | --- |
| Prediction | 80 cases per seed across modes, directed-link ports, route latencies, and success/missing/fault/recovery outcomes; variable-latency and reuse controls | Producer acceptance, exact promise/result/capture edges, immutable actual values, explicit cancellation, no premature PRF write, and event conservation |
| Reset guard | 128 occupied-input/transport/reset-kind/request-kind cells, plus tag exhaustion and recycling | Held payload/identity, accepted transfer drainage, no early reset, stale rejection, local-ID reuse, and explicit provider acknowledgment |
| Completion | 120 producer-set/port-count/killed-subset/hold cases | Pre-edge staging, exact ingress/durable/discard ownership, held outputs, survivor drain, reused owners, late old responses, and duplicates at durable acceptance |
| Operand delivery | Per profile: 108 partial-capture/wait/reuse/squash cells; 32 or 64 bank cells; 24 or 48 replica cells | Expected values and generations, actual bank/link quotas, retained partial operands, cancellation, and both replicas' accepted-write history |
| UVM backend | Per profile/seed: 412 legal rename cells and 180 scheduling cells; four profiles and two seeds | Real sequencer/driver, accepted-event monitor, independent lifetime/value/placement scoreboard, native covergroups, and exact checker controls |
| Memory | Per seed: 144 split-store/coherence, 22 resource/Sv39, eight recovery, and 20 warm-reset cells | Actual delivery, compact LSQ, cache, service/MMU, reset guard and coherent-peer RTL with independent bytes, ages, transactions and stage ledgers |
| Actual core | Per seed: 36 workload/mode/steering/pressure cases and 38 pause/reset cases | Independent RV64 retirement and byte-memory reference, cross-mode trace/CSR comparison, physical-store authorization, reset prefix preservation and IRQ admission blocking |

The six warning-fatal lint profiles elaborate the actual qualified core at widths four/six, one/four banks, and tight/wider memory capacities. Prediction, completion and the reset guard are checked in their real integration context; no warning class is disabled. Reduced standalone configurations have their own simulation/formal evidence and are not claimed as separately warning-free lint tops.

The four runtime profiles are centralized, banked, clustered with queue balance, and clustered with source locality. Banked/clustered settings exercise one/two read and durable-write ports, bounded directed links, and positive local/remote latency. Backend qualification uses ROB16 and 40 physical registers per namespace; actual-core qualification uses ROB16 and 48 registers. These are finite configurations, not arbitrary-capacity results.

The actual-core programs vary an integer dependency chain, independent integer work, and integer/FP source movement while retaining real branch, cache, memory and divide traffic. Every ordinary case contains 248 retirement records, including its terminal trap. The pressure profile must demonstrate actual six-lane allocation and retirement under the declared pressure check. FP setup is allowed to retire before pressure is armed; release requires a full ROB and the actual complete frontend offer.

Reset targets include partial collection/routes, remote transfer, held completion, accepted read, accepted head-authorized store, split-store assembly, and a pending interrupt. The reference compares surviving physical bytes against the old architectural prefix before restarting its own epoch. Its new memory image is a distinct copy of independently expected bytes. Separate wait-edge counters bound drain/restart checks even if local reset remains low.

## Recorded independent checks

The following observations come from the declared positive executions. Checker-negative executions contribute no positive points. Counts describe this finite campaign, not an estimate of the entire design state space.

| Campaign | Observed result |
| --- | --- |
| Actual core, ordinary programs | 72 cases; 17,856 architectural records; 66 cross-mode trace comparisons; 72 final CSR checks |
| Actual core, pause/reset | 76 cases: 38 warm resets and 38 pause/drain cases; 20,546 architectural records; 152 checked stale responses; 36 checks of blocked IRQ offers |
| UVM backend | Eight profile/seed runs; 3,296 rename and 1,440 scheduling points; all 2,434 ordinary bins hit; zero of 19 illegal bins hit |
| Operand collection and banks | 5,621,284 independent checks; 864 collector, 384 bank-contention and 288 replica/collision points |
| Completion buffer | 120 cases; 20,097 checks; 2,280 ingress results = 1,038 durable completions + 1,242 discards |
| Integrated memory | 388 cells; 189,705 independent checks; 288 split-store/coherence, 44 resource/Sv39, 16 recovery and 40 warm-reset cells |
| Prediction | 160 cases; 3,494 fixture checks and 115,578 monitor checks; 540 promises = 216 fulfilled + 324 cancelled |
| Reset guard interface | 128 cells; 6,332 checks; tag exhaustion, provider barrier recycling and local-ID reuse reached |

Both core reset campaigns observed occupied mask `0x6f`, covering groups 0, 1, 2, 3, 5 and 6. They did not establish actual-core occupied-target coverage for translation group 4 or snoop group 7. The guard's modeled-input matrix and the integrated-memory translation/coherence cases are separate contributions. The completion campaign also checked 5,008 held-output samples, 120 owner-reuse cases and 120 exact-edge duplicate cases.

## Exact checker controls

Native negatives cover lost operand routes, incorrect prediction deadlines, premature reset, unsolicited recycle acknowledgment, wrong load values, wrong completion values, lost collected sources, and architectural corruption. UVM negatives cover incorrect durable values and illegal same-edge first-ingress-to-durable acceptance. The UVM executable also runs the native early-busy-clear checker through an explicitly declared native failure protocol. These are observation/checker corruptions, not RTL mutation-coverage claims. No rejected run contributes positive functional coverage.

The runner distinguishes actual UVM report IDs from IDs quoted in payloads, checks exact supported integer exit codes, rejects mixed failure/success outcomes, and leaves failed receipts failed if coverage validation fails. Its 39 disposable metadata/parser tests do not execute hardware and are reported separately from simulation evidence.

## Reduced actual-RTL proofs

The [formal campaign](formal/README.md) instantiates the actual bank arbiter, base/predictive operand fabrics, and completion buffer. Its executed manifest passed 17 safety configurations, 98 reachability goals, and two exact checker negatives. Its 27 acceptance/solver fixture tests also passed; those tooling tests are distinct from the hardware proofs. Each case binds the source snapshot, parameters, bounds, solver/frontend identities, commands, full safety/cover logs, SMT model and VCD witnesses. The runner checks the retained solver arithmetic regression and rejects unknown, timeout, partial-bound, missing-cover or stale-artifact results.

These proofs cover reduced ownership, value, arbitration, timing, cancellation and bounded progress properties under documented assumptions. They do not prove arbitrary backend scheduling, a complete core, an arbitrary external coherence fabric, or the reset guard. Exact array/SVA lowerings are recorded; assertions are not removed.

## Preserved earlier evidence and remaining work

Both original CPU14 wave certificates revalidated successfully: wave one retains 47 bound inputs, 18 positives and five exact negatives; wave two retains 50 inputs, 22 positives and 11 exact negatives. Their source inputs and published certificates remain unchanged. The [prior-gate record](evidence/wave3-preservation.json) preserves actual validation output and distinguishes validation of existing executions from rerunning hardware.

All 141 inputs bound by the published CPU13 graduation record are unchanged. Read-only revalidation in the genuine preserved GitHub tool/path environment passed all 751 canonical outcomes (694 positives and 57 exact negatives), 14 safety cases, 84 covers, and eight supplemental fusion guard negatives. An initial direct-host attempt inspected a separate incomplete development proof directory; both that failure and the successful correct-environment log/receipt are preserved. No CPU13 proof, source or receipt was rewritten. This validates the existing CPU13 evidence; it does not execute all inherited programs on the new CPU14 configurations.

The [requirement ledger](requirements.json) keeps every original V001–V014 and G001 obligation open. Current finite contributions do not establish independently scaled DTLB-port, LSQ-search and cache-bank bandwidth. The memory recovery fixture combines actual miss merging, late-store resolution, load return and optional peer probe, but has no backend branch-resolution/architectural-commit input on that same edge. Broader workload/resource/fairness/recovery products and execution of inherited workloads across the new CPU14 configurations remain to close full wave three.

Simulation counters are not achieved frequency, area, power, CDC/RDC sign-off or a timing-channel proof. The finite UVM bin inventory describes the implemented campaign; complete observation of those bins does not silently expand its declared domain.

## Reproduce

```sh
make bootstrap14 CPU=14
make bootstrap14-formal CPU=14
make wave3 CPU=14 JOBS=1
python3 tools/cpu14-wave3.py validate
```

`make wave3` runs the declared native/UVM campaign, checker controls, reduced formal campaign, independent validators and curriculum-link checks. It records finite qualification progress and does not grant stage graduation. `make wave1 CPU=14` and `make wave2 CPU=14` reproduce the preserved milestones. CI runs all four jobs independently and preserves actual evidence, including failures.
