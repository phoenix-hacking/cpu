# CPU14 — Six-wide scalable backend

**Status: waves one and two are complete; wave three qualification is in progress.** CPU14 remains an in-progress stage: all fourteen original verification requirements and the graduation requirement remain open. Prerequisite: [CPU13](../cpu13/README.md). Next: [CPU15](../cpu15/README.md).

The [three engineering waves](wave-plan.md) separate implementation and finite evidence from full-stage qualification. A completed wave is a bounded milestone, not a percentage of CPU correctness or full verification closure.

## Wave-three qualification progress

The standalone [banked-cache component](verification/validation-banked-cache.md)
is complete for its declared finite test domain. It adds real one/two-port bank
arbitration and a regression for a held response allowing a younger read to
overtake an accepted store. Run `make banked-cache CPU=14 JOBS=1` after installing
the CPU14 tools. This component release does not yet connect the new cache to
`cpu14_qualified_core`; full CPU14 graduation remains open.

The new `cpu14_qualified_core` adds deterministic ALU operand reservations and a retained quiesce/reset boundary. It connects the six-lane backend, real memory service, and independent architectural checks while preserving the earlier implementations. The [wave-three validation report](verification/validation-wave3.md) states the current execution boundary and remaining full-stage obligations; the [contract](verification/wave3-contract.md) and [port reference](verification/wave3-interface.md) define the implementation.

| Addition | Resulting behavior |
| --- | --- |
| `cpu14_predictive_fabric` | An accepted integer ALU request reserves a result/capture edge. Matching actual data launches the route; missing, faulting, killed or replaced ownership cancels it. Variable-latency units and loads do not make unconditional promises. |
| `cpu14_qualified_backend` | Actual captured ALU data can feed dependents before durable completion. Busy clearing, ROB completion and replica writes still require accepted durable writeback. Registered request payloads have explicit dependencies separate from recovery-qualified validity. |
| `cpu14_qualified_core` | Quiesce gates complete dispatch-valid/ready, including IRQ offers, and tracks accepted backend, execution, fetch, translation, cache and physical obligations through drain. |
| `cpu14_reset_guard` | Warm reset requires local drain and the external coherent-idle barrier. External tags survive local reset; exhaustion requires an explicit provider epoch acknowledgment before reuse. |
| Native/UVM/formal qualification | Dense rename and scheduling matrices, partial-capture/reuse/collision cases, staged completion, actual Sv39/coherence interactions, complete-core workloads and reset, exact checker controls, and reduced actual-RTL proofs. |

The native [source/run manifest](verification/wave3-sources.json) declares seven build tiers and separates focused component observations from complete-core execution. The UVM environment uses actual sequencer/driver/monitor/scoreboard components and native covergroup databases. Reduced [formal models](verification/formal/README.md) retain actual DUT RTL and assertions under explicit bounds and assumptions. Neither domain definitions nor component proofs close the full original requirement ledger by themselves.

Reproduce the finite third-wave campaign with:

```sh
make bootstrap14 CPU=14
make bootstrap14-formal CPU=14
make wave3 CPU=14 JOBS=1
```

Use `make test CPU=14` for complete-core cases, `make uvm CPU=14` for the UVM backend matrix, and `make formal CPU=14` for the reduced proofs. The one/two-port and latency profiles are declared in the manifest. Use one native compiler worker to bound build memory.

## Wave-two implementation

The new `cpu14_scalable_core` connects banked operand delivery, staged completion and bounded memory admission to actual execution. The immutable wave-one core remains available as the earlier centralized implementation. The published wave-two finite campaign passed all 22 positive executions and 11 exact checker negatives. That milestone does not close the original stage requirements or grant graduation.

| Delivered source | Implemented behavior |
| --- | --- |
| `cpu14_scalable_core`, `cpu14_scalable_backend` | Six dispatch/rename and retirement lanes by default; centralized, banked and two-cluster delivery modes; compatible fixed execution homes; queue-balance or first-source-locality placement. Ordinary unit and memory operands come from per-source captures. |
| `cpu14_delivery_fabric` | Separate integer and FP namespaces, banked PRF storage with two read replicas, bounded bank reads and remote transfers, three-source token-owned collectors, and explicit route launch, capture and cancellation events. Accepted writes update both replicas atomically. |
| `cpu14_completion_buffer` | A two-entry queue for each of eight producer inputs and two retained output slots. Producer ingress buffers a result; only an accepted durable output completes its ROB owner, clears busy state and writes the PRF. |
| `cpu14_memory_pipeline`, `cpu14_lsq_wave2` | Physically compact LSQ slots, selected AGU mux/adder lanes, independent store-data capture lanes and a bounded translation FIFO. Global serial ordering, exact byte forwarding, replay and held transport ownership remain explicit. |

### Modes, ports and delivery timing

Mode `0` provides centralized logical PRF reads, mode `1` applies bank limits at cluster zero, and mode `2` adds two-cluster placement and explicit remote transfers. Every mode uses the new registered collection and completion stages. Architectural results must agree across modes; timing is not asserted to match the earlier wave-one core.

The default organization has four banks per home/namespace and two read replicas. Banked and clustered read limits are one or two reads per home/namespace/bank/cycle. Durable completion is limited to one or two outputs per cycle; banked and clustered modes also permit at most one write to each home/namespace/bank. Integer x0 is a constant, while FP f0 is ordinary storage. Mode, steering, port limits and route latencies are selected under reset and remain stable during a run.

In clustered mode ALU0, MDU and serial execution belong to cluster zero; ALU1 and FP execution belong to cluster one. ALU/control/memory owners choose a cluster at rename, using either the less occupied unissued cluster or the first source's home when that source is used and is not integer x0. Placement remains fixed for that dynamic owner, and held unit requests retain their payload. The fused immediate-only LUI/ADDI engine remains shared. The implementation still has two ALUs among five ordinary execution ports; six-lane rename and retirement do not imply six-wide decode or sustained six-wide execution.

A route launches only after a granted PRF read or an accepted durable write supplies actual data. It retains that value and promises a capture edge using the configured local or remote latency, each at least one cycle. A killed or replaced consumer cancels the route explicitly. Execution waits until capture is visible. These are deterministic **data-route promises**; the implementation does not predict unfinished ALU/load completion or an uncertain cache hit. The broader speculative wakeup obligation in CPU14-V006 remains open.

### Bounded memory and recovery

The default memory pipeline contains eight LSQ entries, two actual AGU adders, one independent store-data lane and four queued translation requests. Oldest-first admission prevents a full compact LSQ from hiding an older ordinary store from a younger admitted load. Address and data can become ready independently through their collectors, preserving split-store assembly and exact byte-age forwarding.

The inherited service has **one MMU request/response port and one lower physical transport**. Cache line and MSHR capacities remain real parameters, with defaults of eight and four. Additional AGUs provide address preparation capacity; they do not imply additional translation or external-memory transactions per cycle. Accepted stage events and resource pressure counters expose these bottlenecks.

Stores use the inherited **head-authorization rule**: an irreversible write may be sent only when its ROB owner is the head and its address/data are ready. The physical write precedes completion/retirement and is not gated by `commit_ready_i`. Recovery chooses an age-qualified branch or LSQ replay cutoff before durable writes, discards killed speculative owners and preserves surviving obligations. Held killed translation/cache offers retain their original transport identity while draining.

Joint reset clears speculative collector, completion and memory-admission state. The focused memory reset case rejects an old response against a **different new token**; it does not qualify warm-reset token reuse or coherent transactions that survive reset outside the reset domain. Those complete reset/quiesce obligations remain part of CPU14-V014 and wave three.

### Published wave-two evidence

The [implementation contract](verification/wave2-contract.md) and [observed interfaces](verification/wave2-interface.md) define the delivered boundary. The [source/run manifest](verification/wave2-sources.json) and [published certificate](verification/evidence/wave2.json) bind 22 passing positive executions, 11 exact checker negatives, six native build tiers, five strict RTL lint profiles and 50 inputs. The [execution archive](verification/evidence/wave2-run.zip) preserves 90 real compiler, lint and simulation logs/receipts. The [validation report](verification/validation-wave2.md) explains the measured results and scope; the [requirement ledger](verification/requirements.json) records these partial contributions with every original requirement still open.

The two actual-core seeds completed 24 mode/steering/pressure cases and **5,568 retirement records, including 24 terminal traps**. Each seed made eleven bit-exact comparisons against its centralized baseline and checked twelve final CSR states. The actual cores observed 102 full-width allocation bursts, 314 full-width retirement bursts, 312 fused requests and 631 accepted decoded-cache operations across both seeds. They also exercised 916 remote operand routes and independently reconciled accepted delivery, writeback and memory traffic. These are finite functional observations, not sustained six-IPC or silicon timing/power measurements.

Run focused groups from the repository root:

```sh
python3 tools/cpu14-wave2.py lint
python3 tools/cpu14-wave2.py test --group core --jobs 1
python3 tools/cpu14-wave2.py test --group backend --jobs 1
python3 tools/cpu14-wave2.py test --group operand --jobs 1
python3 tools/cpu14-wave2.py test --group memory --jobs 1
```

The complete finite gate is `python3 tools/cpu14-wave2.py wave2 --jobs 1`; publishing its certificate also requires `--publish`. The gate requires the complete declared inventory and binds actual compiler, lint and simulation receipts to the tool identity and input contents. Use one native compiler worker to bound compile memory use. Metadata fixtures are separate from hardware execution evidence. Full inherited regression, UVM/native coverage and stage graduation are not supplied by this finite gate.

## Published wave-one foundation

Wave one supplied the centralized six-lane reference and standalone bank/collector/writeback foundations. Its published finite campaign passed 18 positive runs and five exact checker negatives across nine native build tiers, with eight strict RTL lint profiles.

| Preserved source | Wave-one boundary |
| --- | --- |
| `cpu14_core`, `cpu14_backend` | Six dispatch/rename and retirement lanes by default, sixteen ROB entries, and separate 48-entry integer and FP PRFs; a four-lane reference configuration is also supported. |
| `cpu14_frontend`, `cpu14_predictor` | Six-lane dispatch ownership and retirement training; a four-instruction decode/cache producer feeds a sixteen-entry FIFO. These frontend components are also retained by the scalable core. |
| `cpu14_bank_arbiter`, `cpu14_operand_collector`, `cpu14_writeback_queue` | Standalone bounded arbitration, partial source capture and retained writeback foundations. The wave-one core uses centralized PRF reads and its original single-result acceptance path. |

CPU13's fusion and decoded-operation-cache controls remain available in both core implementations, preserving two original owners and retirement records for a fused pair and authorized-byte/context checks for cached decode. CPU1–CPU13 and the wave-one evidence-bound sources remain unchanged.

The [wave-one contract](verification/contract.md), [interfaces](verification/interface.md), and [validation report](verification/validation.md) retain that milestone's exact scope. Its [certificate](verification/evidence/wave1.json) binds 23 accepted executions, tool/build identity and 47 source inputs; the [execution archive](verification/evidence/wave1-run.zip) preserves the real logs and receipts.

Each six-wide core seed completed eight feature/backpressure cases, 1,680 retirement records, twelve actual six-lane allocation bursts and 112 six-lane retirement bursts, with 52 fused execution requests and 98 accepted decoded-cache operations. Width-four and width-six runs together checked 6,720 retirement records, including 32 terminal EBREAK trap records. Backend and standalone delivery monitors performed 23,938,955 checks. These are wave-one functional observations, not integrated banked/clustered performance measurements.

The earlier finite gate remains reproducible with `python3 tools/cpu14-wave1.py wave1 --jobs 1`. Its certificate is preserved separately from wave-two evidence.

## Remaining qualification

The first two finite engineering milestones are published, and the third-wave qualification campaign now supplies the additional implementation and executable domains above. Complete original interaction products remain open, especially independently scaled DTLB/LSQ-search/cache-bank capacity and simultaneous miss-merge/store-violation/load-return/branch/commit recovery. Broader workload/resource compositions and a complete inherited qualification gate must also be closed. The validation report records each finite contribution and any blocked prior gate; no original verification row or graduation requirement is checked by implementation presence alone.

The lesson below retains the complete CPU14 objective, including that remaining work.

## Width becomes a communication problem

CPU13 reduces instruction-supply work. CPU14 widens rename and retirement to six instructions and scales issue, operand delivery, and address generation. Replicating six ALUs is easy compared with delivering every operand and result at the required cycle. The lesson is to make communication cost visible before assuming a centralized queue and fully connected bypass network will scale.

Six two-source instructions can demand twelve register operands in a cycle, but immediates, constants, already-captured operands, and bypassed values reduce actual PRF demand. Measure that demand. A nominal six-wide machine still issues fewer instructions when execution ports, register banks, DTLB ports, LSQ searches, cache banks, or store-data paths cannot serve them.

## Queue, bank, and cluster choices

Create a centralized six-wide reference configuration first. Then partition the issue queue and PRF into banks or clusters, retaining identical ISA behavior. A cluster contains compatible execution resources, local operand storage/access, and inexpensive local forwarding. Remote consumers use a scheduled transfer or longer bypass path.

The scheduler now needs more than Boolean readiness. An instruction is eligible only if its operands will reach the chosen execution port at the consume cycle, that unit is available, and arbitration grants the route. A tag match does not guarantee a physical path. Deterministic ALU wakeup can announce a scheduled bypass; a load with uncertain latency cannot safely make the same promise without cancellation and replay.

An operand collector retains independently valid sources while competing for bank reads across cycles. If both operands map to one single-read bank, capture the first, then the second. Re-reading a changed or recycled physical owner is forbidden; maintain producer identity through the collector and flush it with its instruction. Replicated PRFs must receive consistent accepted writes.

[BOOM's register-file/bypass discussion](https://docs.boom-core.org/en/latest/sections/reg-file-bypass-network.html) illustrates operand routing, while [Palacharla, Jouppi, and Smith](https://users.cs.duke.edu/~lkw34/papers/palacharla-complexity-isca1997.pdf) explain the historical complexity pressure behind distributed designs. Neither source's numerical configuration is the curriculum's specification.

## Worked locality versus balance example

Place a producer `add p40,p10,p11` in cluster 0. Its consumer `sub p41,p40,p12` can use a local next-cycle path. If the selector moves the consumer to idle cluster 1, a registered remote transfer may add a cycle. On a serial chain, repeatedly crossing clusters can nearly double the assumed one-cycle producer-to-consumer interval. On many independent chains, spreading work may outweigh those transfers.

Compare two steering policies: choose the least occupied compatible queue, or prefer the location of the most critical producer unless that cluster is overloaded. Keep actual transfer latency in the model. “Six issued per cycle” measured with a zero-delay global bus is not evidence that the partitioned implementation meets a six-wide timing target.

Now complete an ALU, multiplier, and two loads together while only two write ports are free. Arbitrate; losing producers retain results and identity until accepted. Do not clear busy state or wake dependents for a result that has nowhere durable or guaranteed to go. A flush during this wait must discard killed results while allowing older survivors to drain.

## Address generation is a complete pipeline

Add AGUs only with matching downstream capacity. A load address flows through translation, permissions, LSQ validation/forwarding, cache access or miss allocation, result return, and consumer wakeup. A store has independently ready address and data halves. Its progress can be limited by store-data reads even when address adders are idle.

With three AGUs and one DTLB port, translation may cap demand at one new address per cycle. With three independent cache misses but one MSHR, miss tracking dominates. With a pointer chain, the next address depends on the preceding load value, so adding AGUs may provide no speedup at all. Distinguish latency and initiation interval in every execution-unit interface.

Retain CPU11's byte forwarding, generation-qualified replay, coherence ordering, and commit-only store permission. Wider parallel requests increase same-cycle races: two loads may merge onto one miss, an older store may reveal a violation while another load completes, and probes may compete with writebacks. Define a consistent event priority and prove that it cannot lose an obligation.

## Incremental SV lab

1. Parameterize six-wide prefix rename/commit while preserving intra-bundle dependency and exception order.
2. Add `bank_arbiter`, `operand_collector`, staged writeback queues, and a timing-explicit bypass interface.
3. Split `issue_cluster` instances, add `operand_transfer`, and implement queue-balance and producer-locality steering policies.
4. Add AGU/DTLB/cache capacity in separate steps; record where extra issue opportunities stop converting to useful execution.
5. Use reduced formal configurations for grant exclusivity, bank conflict retention, age ordering, and flush/reuse. Run inherited SV/UVM suites on both centralized and partitioned versions.

## Measure and graduate

Report architectural IPC and runtime alongside queue occupancy, ready-but-blocked reasons, bank conflicts, local/remote bypass counts, operand wait time, writeback backlog, AGU utilization, DTLB/MSHR pressure, and recovery cost. For synthesis comparisons, use the same constraints and library; simulation access counts alone are not area, power, or achieved frequency.

Use serial ALU chains, independent arithmetic, pointer chasing, independent loads, and mixed FP/integer traffic. Sweep clusters, physical read ports, and remote latency separately. Keep a feature only when its benefit survives the real arbitration and timing assumptions.

Complete [verification](verification.md) and [assessment](../../docs/assessment.md). Explain why a ready operation can still be unable to issue, why a stalled result is owned state, and why adding an AGU can leave performance unchanged. Connect this progression to [source provenance](../../docs/sources.md) and prepare for CPU15's more aggressive speculation without weakening these delivery invariants.
