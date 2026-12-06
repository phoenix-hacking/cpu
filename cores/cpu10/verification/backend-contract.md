# CPU10 backend contract

The [CPU10 backend](../rtl/cpu10_backend.sv) implements explicit physical-register renaming. Integer and FP values live in separate physical register files (PRFs); the reorder buffer (ROB) records ownership, source identities, completion, exception and memory metadata, and retirement order. Its `metadata.value` field is forced to zero and asserted to remain zero. The architectural debug values are reads through the committed maps.

The port and transaction types follow the shared [backend interface](../../cpu08/verification/backend-interface.md). The following details define CPU10's concrete implementation and the scope of its [backend tests](backend-tests.md).

## Structures and capacity

| Structure | Implementation |
|---|---|
| Integer PRF | `INTEGER_REGS` 64-bit values, owner tokens, free bits and busy bits; default 48 |
| FP PRF | Independent `FP_REGS` values and metadata; default 48 |
| Speculative maps | 32 integer and 32 FP physical indices |
| Committed maps | 32 integer and 32 FP physical indices |
| ROB / scheduling records | Circular `ENTRIES` array; default 8; scheduling metadata is held in the ROB entries |
| Held issue requests | One registered request for each of ALU0, ALU1, MDU, FP, and the serial unit |
| Result bandwidth | One accepted response per cycle, selected by round-robin arbitration |
| Dispatch / retirement bandwidth | An accepted prefix of up to two instructions per cycle |

The legal implementation ranges are 2–32 ROB entries and 33–256 physical registers in each namespace. The architectural namespaces each require 32 mappings, independently of the ROB capacity. Integer physical register zero is permanently reserved and always contains zero. Integer `x0` writes allocate no destination; FP `f0` is a writable architectural register and follows ordinary allocation and lifetime rules.

Reset initializes both maps to identity, all values to zero, and physical indices 32 and above to free. The unit campaigns use 36/36 and 33/33 PRFs with an unchanged eight-entry ROB. The latter configuration leaves just one spare physical register in each namespace and forces resource exhaustion without first filling the ROB.

## Rename is an accepted transaction

For every accepted instruction, the backend reserves a ROB record and any required destination in the appropriate PRF. A rejected instruction changes neither the map nor the allocation state. Lane 1 can be accepted only after lane 0 is accepted; it observes lane 0's newly installed mapping. This resolves RAW, WAW and WAR relationships within a bundle in program order.

Sources capture their physical locations before that instruction's destination changes the map. A destination records both the new physical location and the displaced, stale mapping. Separate integer and FP namespaces prevent equal physical indices from being treated as the same value. Destination allocation marks the new physical owner busy.

Allocation observations expose `physical_destination`, `stale_destination`, the decoded operation and source producer tokens. Physical indices are eight bits, so capacity 256 is representable. Initial values use producer token zero. Tokens for all accepted operations, including operations without a destination, are unique nonzero 64-bit instruction identities until a joint reset. Exhaustion is an assertion failure; silent token wrap is unsupported.

### Exact source-token semantics

At allocation, a nonzero `source_token` names the latest **surviving, unretired** destination supplying that source. If its producer has already retired, the source token is zero and the source value belongs to the committed state. Same-edge retirement is applied before allocation, so a producer retiring on that edge is treated as committed. Lane 1 may name lane 0's newly allocated token.

A source token captured earlier is not cleared when its producer subsequently retires. It still identifies the value version captured by that consumer. The PRF's internal owner token may likewise retain a committed producer's identity while its physical location remains protected. Consequently, a monitor must not infer a newly allocated instruction's source token directly from the PRF owner array. It must track the live instruction ledger and committed values.

## Operand readiness and writeback

An oldest-ready scheduler scans surviving entries for each available execution port. It requires every used source's physical busy bit to be clear. Two ALU ports accept ordinary integer and control operations, one MDU port accepts multiply/divide operations, and one FP port accepts FP operations. A reservation prevents two ports from selecting the same instruction.

The scheduler captures source values and identities into a registered request. A blocked request retains its complete payload until accepted. Only a redirect that kills its owning instruction, an external flush, or joint reset may withdraw it. Capturing values does not release their physical locations early; the conservative lifetime policy below remains in force.

The single result port arbitrates fairly among held FU responses. A response must match an issued, unfinished, surviving ROB token. For a successful register-writing operation, the accepted result writes the PRF and clears busy. The newly durable value may be captured into an issue request on that same edge; that request is externally visible after the edge. There is no predicted wakeup or timing-dependent promise of future data delivery.

An unaccepted FU response must remain held by its producer. A stale response is accepted and discarded so that an old response cannot permanently block the FU. It cannot write a new physical owner, clear that owner's busy bit, or wake its consumers. A matching result that carries a fault marks its ROB record complete but does not write the PRF. It reaches retirement as a precise exception.

Execution units must return a result no earlier than the cycle after their issue handshake. The shared registered FUs satisfy this requirement. Zero-cycle combinational issue-to-result responses are outside this interface contract.

## Retirement and physical lifetime

Retirement examines instructions completed before the current edge and accepts the oldest contiguous prefix, subject to `commit_ready_i`. Successful writes update committed mappings. Result data stays in its physical location; retirement does not copy it into a separate architectural register file. Faulting and serial operations retire alone. Retirement of a fault or a serial-flush operation discards younger work and requests the corresponding frontend redirect; the integrated core provides architectural trap-vector handling.

The free set is reconstructed as the complement of:

1. All current committed mappings, including permanently reserved integer zero.
2. Every destination owned by a surviving unretired instruction.

With move elimination disabled, each member of these sets has exactly one owner. For each namespace, the RTL asserts that free registers plus these protected physical locations partition the entire PRF.

This implements conservative stale-destination release. If A writes `x1`, B captures A's result, and younger C writes `x1`, C's new speculative mapping does not free A's physical value. Before A retires, A's ROB record protects it. After A retires, the committed map protects it. It is released only when C commits, at which point every instruction older than C, including B, has retired. A pending store is subject to the same source-lifetime rule.

The `stale_destination` observation provides the overwritten identity for independent checks and teaching. The free-set reconstruction determines actual reclamation, so a destination killed by recovery is also returned without depending on an old free-list snapshot.

## Recovery preserves the exact surviving prefix

An accepted control result whose actual successor differs from its prediction redirects immediately. The branch and all older instructions survive; only younger entries and younger held requests are removed. Previously issued younger responses can still return and are rejected by token identity. Older retirement may occur on the same edge. No new dispatch is accepted on a recovery edge.

The backend rebuilds speculative maps from the **updated committed maps**, replaying the surviving ROB entries in age order. It then reconstructs free sets from the surviving ownership set. This works when nested branches resolve out of order because each recovery uses the currently surviving instruction identities. ROB slot reuse does not change instruction age or ownership; monotonic tokens do.

There is no checkpoint stack or historical free-list snapshot in this baseline. In the classic leak sequence, a physical location is owned before a branch, becomes free when an older overwrite commits, is allocated again by a younger instruction, and is then killed by the branch. It belongs to neither the current committed mappings nor a surviving destination after recovery, so reconstruction returns it to the free set. Tests execute this exact lineage in both namespaces.

An external `flush_i`, or retirement of a fault or serial-flush instruction, discards all remaining speculative work and reconstructs state directly from committed mappings. Source data belonging to surviving instructions is preserved. An external standalone flush is allowed only when there is no accepted, unretired serial side effect: a store already accepted outside the core cannot be undone by clearing a ROB entry. The integrated core's ordinary branch and precise-fault recovery obeys the head-only serial ordering contract. This design favors a transparent small educational implementation: combinational map replay and ownership reconstruction grow with the window and PRF capacities. CPU10 does not claim the timing, area or recovery bandwidth of a banked commercial design.

## Memory, CSR and side effects

The serial unit may issue only the oldest live instruction. It services loads, stores, atomics, fences, privileged operations and CSR operations through the shared frontend/serial engine. Younger arithmetic may execute while an oldest memory operation waits, but a younger store cannot issue past an unresolved older fault or branch. Context-changing operations stop younger frontend dispatch according to the shared core contract.

The backend has no speculative load/store queue, memory dependence predictor, split store-commit queue, or speculative translation walker. Those belong to later curriculum stages. The unit serial BFM checks issue age and retirement metadata; actual memory and CSR behavior is checked by the processor-level suites.

## Reset, assertions and implementation limits

Reset is a joint cold reset of the backend, execution units, serial service and external transaction owners. Reset restarts tokens at one. Keeping a pre-reset external response alive across that reset is unsupported because it could collide with a new token. Ordinary flushes do not reset tokens and are explicitly tested with delayed killed responses.

Assertions cover queue bounds and prefix shape, token exhaustion, zero semantics, committed-map uniqueness, physical ownership and conservation, captured source protection, writeback generation, held issue requests, and the absence of speculative value data in ROB metadata. These are executed simulation assertions; no formal proof closure is claimed.

Move elimination, aliases, early physical release, late allocation, banked PRFs, operand collectors and predicted wakeup are disabled. The baseline allocates one distinct physical destination per actual register write. Adding aliases would require a different ownership partition and alias-aware release/recovery policy.

The teaching decisions follow the supplied *Register Renaming and Physical Register Lifetime — Topic Three*, *Physical Register Files, Operand Delivery, and Bypass — The Seventh Topic*, and *ROB, Retirement, and Recovery* reports. Their project attribution and interpretation are recorded in [sources](../../../docs/sources.md). The crucial distinctions are naming versus stored data, readiness versus promised delivery, completion versus architectural commitment, and restoring mappings versus reclaiming physical ownership.
