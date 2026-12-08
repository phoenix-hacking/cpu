# CPU14 implementation waves

CPU14's goal is the curriculum's six-wide scalable backend. Work is split into three reviewable engineering milestones so each wave delivers bounded, executable progress. The milestones are not equal percentages of verification closure. In particular, wave one does not close any of the original fourteen CPU14 verification requirements or the graduation requirement.

## Wave one: centralized reference and component foundations

Provide CPU14-local backend, core, frontend and predictor modules with a default six-lane rename/retirement interface. Preserve all earlier-stage sources and CPU13 fusion/decoded-operation-cache controls. Retain a four-wide decode producer, five execution request ports including two ALUs, direct centralized PRF reads, and one accepted result per cycle. Support a four-lane reference configuration.

Add independently executable bank arbitration, partial operand collection and staged writeback components. Their tests exercise contention, held ownership, partial capture, stale generations, cancellation, and durable-write/busy-clear boundaries. These components remain outside the core datapath during this wave.

Record strict elaboration/lint, directed backend checks, an actual-core architectural smoke, component checks and checker negatives with exact source/tool/command provenance. Evidence should demonstrate meaningful six-lane behavior without claiming sustained six-wide decode or issue. The original stage ledger remains open; a separate wave gate records the finite milestone.

## Wave two: integrated delivery, clusters and memory capacity

Connect operand collection, PRF banking and staged writeback to the actual CPU execution path. Define configurable read/write ports and replicated-bank consistency before claiming a banked core. Integrate execution-port matching, cluster steering, load balancing, producer locality and explicit local/remote operand-transfer latency.

Define deterministic readiness promises together with guaranteed delivery or cancellation/replay, while retaining separate handling for variable-latency execution. Scale address generation only with corresponding DTLB, LSQ, cache and MSHR capacity and backpressure. Exercise split-store ownership, forwarding, memory replay and precise recovery through the new paths.

Compare architectural traces between the centralized, banked and clustered modes under the same programs and inputs. Reconcile real read, transfer, wait and durable-write counts with the accepted traffic. Wave-two integration results contribute to the original requirements but do not substitute for their complete interaction matrices.

## Wave three: complete stage qualification

Close CPU14-V001 through CPU14-V014 and CPU14-G001 against their original obligations. Complete the declared alias/fault/resource, scheduling/cluster, collector/reuse, writeback/replication, memory/recovery and reset/quiesce interaction matrices. Preserve the inherited CPU13 canonical suites and their architectural equivalence checks.

Complete the stage's ordinary and illegal coverage goals, adversarial checker negatives, and reduced actual-RTL formal safety, reachability and liveness cases with explicit bounds and fairness assumptions. Bind final certificates to the tested sources, tools and commands and run the stage graduation gate before marking any final closure claim.

The final contract remains finite: passing the stage does not establish ISA certification, an unbounded whole-core theorem, physical timing/area/power sign-off, or absence of timing channels.

## Requirement focus by wave

| Original obligations | Wave-one contribution | Remaining stage work |
| --- | --- | --- |
| V001 | Six-lane centralized rename/retirement foundation and directed ownership checks | Full alias, resource exhaustion, width and every-fault-lane matrix |
| V003–V004 | Standalone bank arbitration and partial collectors | Actual PRF integration, complete contention/capture/reuse/recovery interactions |
| V007 | Standalone retained writeback with durable-acceptance boundary | Integrated busy-map/PRF checks under all completion, recovery and reuse overlaps |
| V002, V005–V006, V008–V010 | Interfaces and explicit integration limits | Cluster matching/steering, remote delivery, promises, replicated PRFs and downstream memory scaling |
| V011–V012 | Reused central memory/recovery reference | New clustered store, forwarding, multi-load and same-cycle recovery interactions |
| V013–V014 | Reference-mode and component reset foundations | Cross-mode architectural/counter reconciliation and complete quiesce/reset interactions |
| G001 | Separate source-bound wave gate | Original stage graduation and all inherited/coverage/formal/checker gates |

The [implementation contract](verification/contract.md) and [interface reference](verification/interface.md) define the wave-one boundaries.
