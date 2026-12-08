# CPU13 — Fusion + decoded-operation cache

**Status:** executable implementation; declared finite curriculum qualification complete. All canonical outcomes, positive UVM coverage, declared feature products, measurements and bounded formal obligations passed the source-bound aggregate gate. See the [validation record](validation.md) and [measured design review](design-review.md). Prerequisite: [CPU12](../cpu12/README.md). Next: [CPU14](../cpu14/README.md).

## Reuse decode work and reduce internal traffic

CPU12 supplies more instruction bytes, but recurring code still repeats alignment, decode, operand extraction, branch classification, and rename preparation. CPU13 adds two independent optimizations: fusion represents selected instruction pairs with less internal work, and a decoded-operation cache stores a reusable decoded representation.

RISC-V's simple encoding does not make four-wide decode free. Conversely, an op cache is not automatically beneficial just because x86 cores use one. The experiment measures the saved work against tag/data storage, fill bandwidth, fragmentation, source-switching cost, and timing. [Celio and colleagues' RISC-V fusion study](https://arxiv.org/abs/1607.02318) motivates preserving a simple ISA while recognizing useful internal idioms.

## Worked fusion with architectural boundaries

```asm
lui  x5, 0x12345
addi x5, x5, 0x678
```

The final value is `0x12345678` in this example. A fused execution operation can calculate it directly, avoiding a producer-to-consumer ALU handoff. Yet these remain two architectural instructions, at two PCs, and the first instruction has a defined intermediate value. Preserve both source encodings, lengths, PCs, and retirement boundaries. Count two retired instructions even if the execution engine handled one internal operation.

Use a conservative first design: retain two ROB bookkeeping records, with a fused execution operation providing both required results/metadata. This obtains an execution/decode lesson without pretending every queue entry disappears. If compacting retirement metadata later, prove equivalent observation at every permitted trap/debug boundary. For single-step, disable fusion or explicitly stop after the first instruction with its correct state.

A target entering the second instruction must decode it as an independent instruction with its actual current input. Do not replay a cached fused pair starting from the first PC. Reject fusion across exceptions, control-flow boundaries, unsupported operands, and instruction-fetch faults. Future arithmetic-plus-load fusion is more difficult: if the load faults, the older arithmetic instruction's state must still be represented. RISC-V already compares registers inside conditional branches; blindly copying x86 compare-plus-branch terminology misstates the ISA.

## What an op-cache hit promises

A decoded entry memoizes more than an opcode. It represents particular instruction bytes under a relevant translation, permission, ISA/decode configuration, and code-version state. Store original PCs/lengths, operation fields, boundaries, and context/physical-code identity sufficient to validate the hit. Physical register assignments belong to a particular dynamic rename instance and must not be cached as reusable decoded operands.

Begin with address-linear, fixed-size groups and whole-group hits. A partial hit requires a precise merge of cached and freshly decoded instructions, with no duplication or omission. Store valid-slot masks and branch termination explicitly. Different paths through one fetch granule can leave holes; nominal operation capacity is therefore larger than useful capacity. Add packing only after the simple representation is correct.

The classic [trace-cache paper](https://users.cs.utah.edu/~rajeev/cs7810/papers/rotenberg96.pdf) is a historical contrast: a trace follows a predicted path across basic blocks and can duplicate code. CPU13's initial address-linear cache relies on CPU12's predictor for control flow and is not a Pentium 4 replica.

## Code changes, permissions, and recovery

After a software-required instruction synchronization sequence, no executable representation may retain stale code: raw I-cache bytes, aligner buffers, decoded entries, loop buffers, and pending fills must agree. Implement invalidation or versioning across all of them. The [RISC-V Zifencei specification](https://docs.riscv.org/reference/isa/v20260120/unpriv/zifencei.html) defines the local instruction-stream requirement; CPU6's remote synchronization remains necessary for other harts.

Consider two virtual aliases of one executable physical page. A store through one alias modifies code later executed through the other. Virtual PC and ASID alone do not establish freshness. Similarly, remapping one VA to another physical page or revoking execute permission must not preserve an executable stale op-cache hit. A tag match is not a permission check.

Flushes can race with fills. Record the code/context epoch when decode begins; reject a fill whose epoch is obsolete when installation occurs. Source arbitration between ordinary decode and cached operations must consume exactly one version of each dynamic instruction. Reset invalidates all derived representations and pending ownership.

## SV implementation sequence

Build `fusion_match`, `fused_execute`, `architectural_boundary_metadata`, `op_cache_tag`, `op_cache_data`, `op_cache_fill`, and `frontend_source_mux`. First compare forced-decode and cache-hit runs of identical streams. Then enable fusion with cache disabled, then combine both. Add conflict eviction, mixed compressed lengths, and entry to every legal instruction boundary before optimizing packing.

Keep security-domain tags or flush policy explicit. Preventing a cross-context false hit does not remove all replacement/contention timing channels. Record these effects as an inherited security-study input for CPU26; do not label the op cache secure merely because its architectural outputs match.

## Measurement and graduation

Run a two-by-two ablation: fusion off/on crossed with op cache off/on. Report architectural instructions, internal operations, execution operations, decoder-active cycles, hit operations, source-switch bubbles, occupancy/fragmentation, and refills. Sweep loop size and code alignment while holding semantics constant. A high hit rate may save decode activity without improving runtime if another unit is limiting throughput; activity is only an energy proxy until physical estimates are available.

Complete [verification](verification.md), [assessment](../../docs/assessment.md), and [source attribution](../../docs/sources.md). Explain the intermediate state in the fusion example, prove cached and fresh decode yield equivalent architectural behavior, and show a synchronized self-modifying-code test that invalidates a fill already in flight.

## Implemented feature contract

The initial implementation recognizes canonical LUI/ADDI pairs and keeps two ordinary ROB/physical-register allocations. One fused execution request returns two separately owned results through the shared completion arbiter. The externally driven `single_step_i` observation mode rejects new pairs and limits retirement to one original instruction per cycle, including a pair accepted before the mode changed. It is a verification/control boundary, not an implementation of the RISC-V Debug Module.

The decoded cache is four sets by two ways, with four fixed instruction slots per entry. It sits after the inherited authorized-byte fetch and alignment path. A hit requires the same current bytes, lengths, PCs, valid mask, decode context and code epoch. SATP, privilege, floating-point state and PMP settings participate in context validation; dynamic FRM is restored on each use. No physical register mapping or predictor checkpoint is reused. The cache therefore saves decode work while retaining current fetch, translation and execute-permission checks.

The CPU13-local test and UVM adapters preserve the CPU12 architectural, memory, coherence and frontend ownership checks. Actual full-core and changed-frontend campaigns run in all four feature configurations. Positive coverage databases are compressed losslessly, with source/build/run hashes checked before reporting or merging. CPU11 and CPU12 source files and published evidence remain unchanged.

```sh
make bootstrap
make lint CPU=13 JOBS=1
make qualification CPU=13 JOBS=1 CPU13_WORKERS=2
make graduation CPU=13
```

`qualification` executes or revalidates the complete 751-outcome canonical campaign, positive coverage, feature products, measurements, supplemental per-program fusion guards and all bounded proofs before binding the requirement ledger. The eight supplemental omission negatives remain separate from the original 57 canonical checker negatives. `graduation` recomputes the stored results and rejects missing or stale evidence. The scope remains the declared finite curriculum contract.
