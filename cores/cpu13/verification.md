# CPU13 verification plan

**Executable status and finite graduation:** see the [validation record](validation.md) and the source-bound [requirement ledger](verification/requirements.json). [Lesson](README.md). Inherit [CPU12](../cpu12/verification.md), and run all tests in forced-decode mode as well as cache/fusion-enabled modes.

## Environment and equivalence boundary

Use the shared [SV/UVM environment](../../docs/uvm.md) with fusion-candidate, original-instruction boundary, decoded-cache, source-arbitration, and code-version monitors. The independent SV interpreter always executes original architectural instructions. A second comparison runs identical programs with both optimizations disabled; compare architectural traces rather than internal micro-op counts. The plan follows [verification policy](../../docs/verification.md).

| ID | Stimulus and required behavior | Checker / assertion or formal obligation | Coverage |
|---|---|---|---|
| CPU13-V001 | Generate every supported fusion pattern and near-match varying registers, immediates, lengths, and opcode fields. | Independent eligibility/semantics oracle accepts only declared patterns and checks both architectural results. | Pattern × valid/near-match × alias restriction × compressed length. |
| CPU13-V002 | Execute LUI/ADDI fusion with observations after first/second instruction, including debug single-step if supported. | Original-boundary model checks intermediate state and two instruction retirements despite one execution operation. | Observation boundary × fusion enabled/disabled × destination zero × immediate sign. |
| CPU13-V003 | Enter directly at the second instruction of a previously fused pair, including branch/exception return targets. | Fetch-PC and decode oracle forbids replay of the pair's first instruction or captured prior rename operands. | Entry point × target source × op-cache hit/miss × source register value. |
| CPU13-V004 | Place instruction-fetch faults, illegal instructions, branches, and privilege boundaries within/next to candidate pairs. | Precise-fault checker rejects unsafe fusion and preserves older-only effects. | Boundary type × first/second member × fault phase × cache state. |
| CPU13-V005 | Reuse cached decoded groups with different dynamic register mappings and operand values. | Rename-independent cache-content checker plus ISA trace comparison; no cached physical producer IDs reused. | Group × dynamic map change × branch epoch × repeated execution. |
| CPU13-V006 | Alternate cached and ordinary decode sources under backpressure and same-cycle hit/fill/redirect. | Unique-delivery ledger ensures each dynamic instruction is accepted exactly once and in order. | Source transition × stall × redirect × partial group. |
| CPU13-V007 | Exercise fragmented groups, branches in every slot, immediate-heavy groups, and same-set conflicts. | Entry validity/packing checker validates PCs, offsets, payload ownership, and replacement without corruption. | Occupancy × branch slot × group size × victim/way. |
| CPU13-V008 | If partial-hit merging/compaction is enabled, fill disjoint/overlapping paths through one granule. | Independent slot-coverage model proves no duplicated or omitted architectural instruction after merge. | Partial mask overlap × fill order × entry point × compaction outcome. |
| CPU13-V009 | Modify code and execute required FENCE.I while old decoded fill/loop-buffer/instruction responses are pending. | Code-version ledger invalidates all executable representations; stale fill cannot reinstall old semantics. | Representation × fence phase × modified instruction length × fill arrival. |
| CPU13-V010 | Remap same VA, execute physical synonyms, revoke execute permission, and switch ASIDs/security contexts. | Translation/permission/code identity oracle checks hit validity and fault behavior independently of cache tag match. | Homonym/synonym × context × permission × cache state. |
| CPU13-V011 | Compare fusion off/on crossed with op-cache off/on over randomized legal programs and exception schedules. | Metamorphic architectural trace equality; instruction and internal-operation counters checked against distinct definitions. | Four modes × instruction family × trap/debug event × hit rate. |
| CPU13-V012 | Reset or context-flush during lookup, fill, replacement, and source handoff; return stale fill afterward. | Representation ownership/reset ledger prevents executable stale entries and ghost queue output. | Cache phase × old epoch × source × reset/flush type. |

## Recovery and coverage closure

Bias tests toward alignment boundaries and alternate entry points, not just one hot loop starting at its first instruction. Execute legal software synchronization before requiring new instruction visibility; the checker must not impose coherence stronger than the ISA/platform contract. Maintain context-policy tests separately from timing-channel experiments: correct tags do not prove absence of replacement interference.

Reduced formal targets are fusion equivalence at every preserved architectural boundary, cached-versus-fresh decode equivalence, unique source delivery, and no obsolete code-version installation. Optional packing and partial-hit logic need separate proof/coverage before enablement. Disable fusion under unsupported debug observation rather than silently weakening single-step semantics.

Graduate with inherited suites, all baseline bins, explicit optional-extension status, and [assessment](../../docs/assessment.md). Negative-checker experiments must detect a stale synchronized-code hit and a fused pair reported as one retired instruction. Record architectural instruction counts, decoded operations, and execution operations separately. Source authorities and research analogies are linked in [sources](../../docs/sources.md).
