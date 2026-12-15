# CPU10 recovery progress implications

These supplemental queries close a precise premise in the conditional drain
argument. They append two independently checked implications to the **exact
archived arbitrary-state SMT model** from the existing production-source
compilation. The existing transition, source harness, 26-conjunct invariant,
input-domain assumption, selector and assertions remain byte for byte unchanged.
The original assertion is never assumed. The query uses the original `_u`
predicate, while `_i` and `_h` are independently checked to be true.

## What is proved

For an early redirect (redirect asserted, no external flush, no retirement full
flush), an issued, previously incomplete `OP_CONTROL` owner in the current ROB
survives in the next ROB with the same token and complete uop, `done=1`, and valid,
nonfaulting completed metadata with the matching token. Its completed next PC
differs from its prediction. This includes a destinationless branch behind an
older instruction. For external or retirement full flush, the next ROB occupancy
is zero and both next entries are invalid.

Each query first checks satisfiability of the original invariant and its own
antecedent. It then adds the negated consequence and requires unsatisfiability.
Antecedent satisfiability is an arbitrary-state nonvacuity check; separately
archived reset-driven witnesses establish reachable behaviors. These queries
alone do not claim universal progress or unconditional service.

## Exact projection

The helper parses the production SystemVerilog packed type declarations and
derives every field's width and offset, including nested uop and result fields.
The derived 363-bit uop, 531-bit result, 1195-bit entry and 2390-bit two-entry next
ROB must match the named wire declarations in the frozen SMT model. Both halves
of the next ROB are considered as an unordered set, so the proof does not assume
an unpacked-array index endianness. The complete derivation is archived in
`derivation.json`. Only the small SMT suffixes are duplicated here; the exact
solver input is reconstructed from the already archived source model, with
before/after SHA-256 identities recorded for the complete query.

## How this completes the fairness argument

After the final allocation there are at most two incomplete live owners. Every
early branch redirect now demonstrably completes one such owner. The separately
proved stable-identity consequence prevents that surviving owner from becoming
incomplete again, and conservation prevents replacement without allocation.
Thus only finitely many early branch redirects can interrupt scheduling. Full
flush drains the ROB directly. The existing finite rank, oldest-source readiness,
held-request retention, live conservation and round-robin implications then
compose with the explicit eventual issue, result and retirement service contract
in the formal completion document. No fairness premise is added to safety.

```sh
python3 tools/cpu10-backlog7-formal-progress.py prepare
python3 tools/cpu10-backlog7-formal-progress.py queries --resume
python3 tools/cpu10-backlog7-formal-progress.py check
python3 tools/cpu10-backlog7-formal-progress.py self-test
```

Execution uses Yices 2.6.5 and the exact pinned Yosys `smtio` one-state function
unroller used by the safety campaign. It memoizes applications of unchanged
source functions, preserving all bit widths and assumptions while emitting a
quantifier-free bit-vector query. The complete resulting solver stream is also
archived. The initial direct uninterpreted-function attempt was killed without a
solver answer and is retained under `attempts/`; it supplies no accepted cell.

Portable acceptance needs Python and committed source
and artifacts. A timeout, unknown result, unsatisfiable antecedent, changed query,
changed model, or noncanonical solver log fails acceptance. These four cells do
not by themselves close CPU10-G008; its completion helper must also accept the
entire induction, consequence, reachability and actual-source mutation campaign.
