# CPU5 mandatory scenarios and graduation review

This review binds the original nineteen scenario requirements and the original
stage closure text to executable evidence. It does not change their titles or
interaction dimensions. The aggregate refuses to close while any mandatory
scenario, inherited regression, teaching artifact, checker validation,
controlled measurement, formal qualification or external boot prerequisite is
open. Earlier evidence and the original ledger are preserved by the repository's
final-batch historical validation gate.

## Five milestones and their evidence

| Original milestone | Checked evidence |
|---|---|
| RV64 integer foundation | V001/V002: independently decoded RV64 arithmetic, all word sign extensions, shifts, M corners and RV64 compressed distinctions. The prior core campaign checks actual retirements against its SV architectural model. |
| Atomics and ordering | V003–V005: independent reservations and byte memory, AMO old/new values, full encoded acquire/release and FENCE relation matrix; formal ownership, SC predicate, serialization and fair endpoint completion. |
| Floating-point state | V006–V008: unrestricted independent bit-vector SV numerical algorithms; 17,856 external vectors, 12,302 operation/precision/class/flag witnesses, 5,000 arbitrary raw operands, 24,604 actual-core witness programs; exact rounding/boxing/flags, FS state and CSR ordering. |
| Privilege and translation | V009–V015 and V017: M/S/U delegation and returns; Sv39 permission hit/walk parity; faults, leaf sizes, legal PTE writes/fences, stale epoch drain, instruction aliases and original fault PC; formal actual CSR and walker proofs. |
| Platform integration | V016/V018/V019 and G009: hierarchy byte ownership, reset/error campaigns, actual M/S/U handoff × field × region matrix with exact refusals/repairs, and configured OpenSBI/Linux through userspace in RTL. |

## Original adversarial obligations

The previous privilege and fourth-batch campaigns explicitly pair permission and
fault classes with cached translations and delayed walks. Their core reference
performs its own Sv39 and protection checks. Software PTE updates occur through
actual architectural stores followed by required synchronization. The
self-modifying-code matrix uses real S-mode stores, SFENCE.VMA and FENCE.I.
Alignment failures are checked as precise traps under the supported contract.
These records remain separate from the kernel milestone; a boot log is not
used as proof of an arithmetic, translation or ordering scenario.

The formal archive proves the stated reduced reservation, serialization,
permission, epoch, privilege and oldest-fault properties. It separately proves
progress under written service conditions, retains reset-grounded premises and
counterexamples, and documents the LR/SC reservation/interference conditions.
Original word-sign, stale-permission and FP-rounding corruption controls remain
required, together with the new actual RTL corruptions and repaired replays.

The canonical six-tier regression includes fast, architecture, floating point,
cache, SoC and real UVM campaigns and every declared negative. The controlled
cache experiment runs identical loads, byte data and endpoint latency with and
without caching; its raw traffic/cycle/resource observations are retained in
the fourth-batch archive. The existing teaching artifact and annotated trace
are a prerequisite, not replaced by this aggregate document.

## Coverage exclusion review

Reviewer: CPU5 verification agent (ChatGPT), 2026-12-14. The review checked each
exclusion against the implemented serialized-core contract and the retained
finite enumerators. These exclusions describe unsupported or impossible cells;
none excludes a reachable required positive/fault outcome merely because it is
inconvenient to test.

- The serialized core has one accepted transaction, one walker, no L1 data
  cache and no independently occupied store buffer. A second simultaneous
  instruction/data walker winner and a buffer remaining occupied across FENCE
  retirement are therefore unavailable. Endpoint ownership and fence-empty
  assertions check the underlying supported behavior.
- This core cannot issue a younger software PTE store while an older fetch is
  blocked. Architectural update tests complete stores and synchronization in
  order; independent MMU phase tests still inject fences during accepted reads
  and require stale-response drain/restart.
- Integer division has no synchronous arithmetic exception. Implemented divide
  and FP execution are combinational, so their live phases are execute/commit.
  Fault coincidence uses actual FP-disabled, memory/atomic and walker faults.
- An aligned two-byte compressed instruction cannot cross a page. Low PPN bits
  in a base-page leaf select physical pages; malformed low PPN alignment is a
  superpage condition. Binary64 values have no narrower NaN-box requirement.
- A cache hit makes no downstream refill request, and a clean/invalid victim
  makes no dirty writeback. Error-on-absent-transaction combinations are
  impossible; every reachable beat error/backpressure combination is checked.
- Every implemented SFENCE address/ASID scope conservatively invalidates both
  TLBs. No selective survivor is promised. A previously held translation result
  may complete before the fence; subsequent lookup must obey the new epoch.
- The FP class/flag enumerator excludes only combinations prohibited by numeric
  semantics, including exception precedence, exact minimum-subnormal spacing,
  sign-aware cancellation, conversion saturation and after-rounding tininess.
  Each retained cell has an independent exact witness; exclusions are computed
  analytically, never inferred from absent DUT samples.
- Formal capacity reductions and explicit fairness are documented in
  FORMAL_README.md. They bound a proof's scope and do not remove any scenario
  from the full-capacity executable Vxxx qualification.

`cpu05-backlog5-graduation.py` revalidates prerequisite measurements and the
canonical ledger mapping, records each prerequisite row digest and every bound
archive hash, and emits proposals for G004/G007 only after all prerequisites
pass. Its qualification cells record successful executable evidence checks;
expected negative outcomes are never counted as architectural functional bins.
