# CPU14 — Six-wide scalable backend

**Status: wave one of three is complete.** The published finite campaign passed 18 positive runs and five exact checker negatives across nine native build tiers, with eight strict RTL lint profiles. CPU14 remains an in-progress stage: all fourteen original verification requirements and the graduation requirement remain open. Prerequisite: [CPU13](../cpu13/README.md). Next: [CPU15](../cpu15/README.md).

## Wave-one implementation

The first of [three engineering waves](wave-plan.md) provides a centralized six-lane reference core and standalone operand-delivery foundations. A completed wave is a bounded milestone, not a percentage of CPU correctness or full-stage verification closure.

| Delivered source | Current boundary |
| --- | --- |
| `cpu14_core`, `cpu14_backend` | Six dispatch/rename and retirement lanes by default; sixteen ROB entries; separate 48-entry integer and FP physical register files. A four-lane core reference configuration is also supported. |
| `cpu14_frontend`, `cpu14_predictor` | Six-lane dispatch ownership and retirement training; four-instruction decode/cache producer feeding a sixteen-entry FIFO. |
| `cpu14_bank_arbiter` | Per-bank bounded grants and round-robin arbitration for persistent operand requests. |
| `cpu14_operand_collector` | Three independently captured sources per consumer, explicit granted-read responses, generation-qualified bypass, partial retention and token-qualified cancellation. |
| `cpu14_writeback_queue` | Retained output queues, producer backpressure, stale-owner rejection, and busy clear only on a durable output handshake. |

The actual core retains two ALUs among five execution request ports, centralized PRF reads, and one accepted result per cycle. The bank arbiter, operand collector and staged writeback queue are standalone test targets in this wave. They are not connected inside the core. Six-lane dispatch bursts and retirement capability do not imply sustained six-wide decode or six-wide issue.

CPU13's fusion and decoded-operation-cache controls remain available, with two original owners and retirement records for a fused pair and current authorized-byte/context checks for cached decode. Existing CPU11 memory, translation, cache and service machinery is reused at its original throughput. Earlier CPU sources are unchanged.

The [implementation contract](verification/contract.md), [interface reference](verification/interface.md), and [validation report](verification/validation.md) define the delivered boundary. The [published certificate](verification/evidence/wave1.json) binds all 23 accepted executions, tool/build identity and 47 source inputs; the [execution archive](verification/evidence/wave1-run.zip) preserves the recorded logs and receipts. The [requirement ledger](verification/requirements.json) records these finite contributions and remaining full-stage work without marking any original requirement checked.

Each six-wide core seed completed eight feature/backpressure cases, 1,680 retirement records, twelve actual six-lane allocation bursts and 112 six-lane retirement bursts, with 52 fused execution requests and 98 accepted decoded-cache operations. Width-four and width-six runs together checked 6,720 retirement records, including 32 terminal EBREAK trap records. Backend and standalone delivery monitors performed 23,938,955 checks. These counts describe the finite functional campaign; they do not establish sustained six-IPC execution or integrated banked/clustered performance.

### Run the finite wave

From the repository root:

```sh
make lint CPU=14
make test CPU=14 JOBS=1
make unit-test CPU=14 JOBS=1
make wave1 CPU=14 JOBS=1
python3 tools/coverage-audit.py --cpu 14 --validate-evidence
```

`test` runs the actual-core smoke group; `unit-test` runs the independent backend and operand-delivery groups. `wave1` binds the declared runs, strict lint, tool/build/source provenance and checker negatives, then runs the evidence-driver and curriculum checks. `regress CPU=14` names this same finite wave. Complete UVM/native coverage and full-stage graduation remain later-wave gates.

Use one native compiler worker for these core builds to bound compile memory use. The actual-core fixture retains the default cache geometry and uses a separate one-word ADDI/BNE loop for repeatable decoded-cache hits. Its stalled cases first establish a full ROB and at least `WIDTH` queued operations through public observations, then require actual configured-width allocation and retirement. The [validation report](verification/validation.md) records the fixture findings, measured results and remaining scope.

### Remaining waves

**Wave two** connects banking, collectors and staged writeback to actual core execution, introduces execution-port/cluster matching and steering, models local and remote delivery latency, and scales AGU/translation/LSQ/cache capacity with explicit backpressure.

**Wave three** completes the original V001–V014 interaction matrices, centralized/banked/clustered architectural and counter comparisons, reset/quiesce obligations, inherited suites, UVM coverage, checker negatives and bounded formal qualification before stage graduation.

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
