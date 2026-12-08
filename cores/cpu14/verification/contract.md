# CPU14 wave-one implementation contract

CPU14 develops a scalable six-wide backend in three engineering waves. Wave one establishes an executable centralized reference and independently testable operand-delivery components. A wave-one pass is not completion of the CPU14 stage: the original CPU14-V001 through CPU14-V014 obligations and CPU14-G001 remain open until their complete qualification evidence is available. The wave boundaries are in [wave-plan.md](../wave-plan.md).

All processor, execution, memory-reference and testbench behavior remains SystemVerilog. The CPU14 source list reuses immutable earlier-stage modules and adds CPU14-local implementations. CPU1 through CPU13 sources must remain unchanged by this wave.

## Central reference

The default core has six dispatch/rename lanes, six retirement lanes, sixteen ROB entries, and separate 48-entry integer and floating-point physical register files. The core also supports `WIDTH=4` as a reference configuration. The standalone backend supports widths one through six, with at least as many ROB entries as lanes and at most 32 entries.

Accepted dispatch is a contiguous prefix. Each later accepted lane sees all earlier accepted destination mappings, while its source mappings are captured before its own destination update. Register ownership includes the dynamic instruction token; reusing a physical index must not allow an obsolete result to affect a newer owner. Integer x0 remains immutable, and integer and floating-point mappings retain separate namespaces.

Retirement is an ordered prefix of completed instructions. A fault, serializing boundary, backpressure, or single-step limit terminates that prefix. Every valid lane retains its original instruction metadata and retirement token. Result acceptance and retirement remain separate boundaries; newly accepted results do not become same-edge retirement candidates. Branch recovery retains the redirecting instruction and older work; inclusive replay also removes the replaying instruction. Held requests and arriving results are checked against the surviving owners.

This reference retains five execution request ports: two integer ALU ports, one multiply/divide port, one floating-point port and one serial service port. Memory completion and the two completion records of a fused operation share the inherited single-result acceptance path with ordinary execution. The actual core still reads the centralized PRFs directly. It does not instantiate the new bank arbiter, collector or staged writeback queue.

The frontend retains a four-instruction decoder/decoded-operation-cache producer and a sixteen-entry instruction FIFO. It can assemble six-instruction dispatch bursts from that FIFO. This is not a sustained six-instruction decode or six-instruction issue claim. Retirement, predictor training, ownership tracking and recovery observation use all six lanes. Short groups retain the inherited control/fault/FTQ-pressure drain conditions.

CPU13 fusion and decoded-operation-cache controls remain available. A fused LUI/ADDI pair keeps two ROB owners, two destination versions and two architectural retirement records. The decoded-operation cache remains downstream of current authorized instruction bytes and retains code/context qualification and invalidation. CPU11 memory speculation, translation, cache, service and recovery machinery are reused at their existing throughput; wave one adds no AGU or memory port.

## Standalone bank and collector components

The bank arbiter accepts persistent requester slots with explicit bank indices. Each bank grants no more than its configured number of read opportunities in a cycle. Round-robin position advances after grants. Its fairness claim assumes a continuously asserted request keeps the same bank and that the bank continues offering the configured opportunities. A rejected requester must retain its request until it can capture data or is cancelled.

The operand collector has one token-owned slot per consumer and three source positions per slot. Unused and zero sources are immediately satisfied with zero; immediate sources capture their provided values at allocation. PRF sources request their indexed bank unless a matching bypass is available. Bypass-only sources wait for a matching bypass. Matching uses physical index and generation, and bypass consumes no PRF read opportunity.

A PRF response is captured only on its corresponding granted-read edge and only when its consumer token, physical index and generation match the retained request. An absent or mismatching response leaves that source pending. This is an explicit granted-read sampling interface: delayed memory-like returns without a current matching grant are not supported. Integration must provide the promised response timing or add response ownership and replay logic.

Captured values are retained while other sources wait, including across producer-index reuse. A packet becomes valid after all source positions are captured and remains owned until its consumer accepts it or the owner is killed. A slot does not free and refill on the same edge. Per-slot kill is token-qualified; flush and reset cancel all slots. The component is a collection stage, not an execution scheduler or a speculative readiness-promise implementation.

## Standalone staged writeback

The staged writeback component has a FIFO for each output write port. Fair ingress arbitration accepts at most one new live producer per available output lane per cycle. Acceptance transfers the result into a retained queue entry; it does not assert a durable PRF write or clear a busy bit.

The caller supplies the current physical destination ownership table. Every accepted and offered result is checked against destination index, instruction token and generation. Flush, age recovery, and changed ownership suppress obsolete results, including previously queued ones. Obsolete producer responses can be accepted and discarded so cancelled producers can drain.

Only a currently live output handshake asserts `durable_write_o` and `busy_clear_o`. The caller must couple that handshake to the actual durable PRF update and busy-state update. While a live output is blocked, its value and identity remain retained. This component does not itself implement PRF storage, replication, bank write routing, forwarding, or the core's busy map.

## Evidence and measurements

Wave-one evidence must distinguish actual-core execution from isolated leaf tests. Standalone bank, collector or writeback results cannot establish an integrated banked or clustered CPU. Width, capacity, tool, command, source hashes and checker outcomes must accompany recorded runs. Expected-failure runs must identify the intended checker; an unrelated failure is not positive evidence.

Six-wide allocation and retirement activity is measured from the corresponding valid-lane vectors. The inherited `quad_dispatch` field and `dispatch_pairs_o` counter retain their historical meaning of exactly four-lane dispatch events. They must not be relabeled as six-wide throughput counters.

Collector `bank_reads_o` counts granted read attempts, including an absent or mismatching response; `bank_conflicts_o` counts pending PRF-source cycles that lose bank arbitration. Bypass captures and rejected matching-interface responses have separate counters. Writeback enqueue, durable-write and discard counters describe their distinct ownership boundaries. These are functional activity counts, not physical energy, frequency or area estimates.

Wave one does not claim the original stage coverage matrix, reduced-formal closure, complete inherited-regression qualification, clustered scheduling, remote operand delivery, deterministic wakeup promises, banked/replicated PRF consistency, increased memory execution capacity, or reset/quiesce closure across those future structures. Those obligations remain explicit in the original requirement ledger and later waves.
