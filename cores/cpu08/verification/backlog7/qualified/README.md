# CPU8 source-derived proof qualification

This archive completes the original CPU08-G008 obligation using the actual
production `cpu08_backend.sv`. The immutable `formal` frontend and `proof`
arithmetic/cover preparation remain part of the derivation. The final checker
is `python3 tools/cpu08-backlog7-qualification.py check`; `self-test` rejects
damaged outcomes, commands, models, mappings and actual-input observations.

## Exact composition

All 54 original query obligations remain mandatory. Fifty are accepted from
the frozen proof campaign. Captured operands are the conjunction of 24 exact
clauses: two old slots by two surviving slots by three operands by retained or
delivered behavior. Stable FU requests are the conjunction of 15 exact clauses:
five FUs by stalled, same-identity or new-request behavior. Two solver proofs
equate these conjunctions with the original SystemVerilog `!bad_operands` and
`safe_holds` predicates. The final two direct consequences retain the original
selector and model. Thus 43 new query records plus 50 original records discharge
all 54 original obligations; no timed-out or solver-EOF attempt is accepted.

Each partition changes only the generated asserted predicate. Original current
invariant assumptions, instruction-kind premises, transition functions, state
variables and interface domains remain byte-for-byte intact. The original
initial-state predicate for induction and repair is explicitly required to be
constant true. Partition equality retains all 64 data/token bits and every bit
of the 812-bit held request. No completion/service/fairness assumption is added
to safety. The equivalence theorems validate the packed-field mapping and the
complete conjunction against the compiled source observers.

The complete model has two circular entries, all five FU ports and both dispatch
lanes, four architectural names in each integer/FP namespace, and six allocated
lifetimes. It permits arbitrarily many delayed cycles. Those geometry/name and
finite-allocation bounds are explicit; this is not unrestricted token-wrap,
ISA, physical-design or timing signoff. Safety and conditional eventual-service
progress use the unchanged scope documented in `../proof/README.md`.

## Execution and consumption

The solver explicitly selects Z3's quantifier-free bitvector logic after the
SMTBMC unrolling pass removes state-sort applications. This affects solver
strategy, not formulas. Solver logs and exact commands are retained. Every new
query hashes its actual BUILD input and compares it with the decompressed
archive immediately before and after execution, recording both times and file
metadata. Portable checks validate those records without BUILD or external
executables. The separate `proof-inputs` audit records the earlier original
campaign's observation timing honestly and maps every accepted query.

Replay preparation:

```
python3 tools/cpu08-backlog7-qualification.py prepare
python3 tools/cpu08-backlog7-qualification.py queries --select '*' \
  --yosys-pythonpath PATH_TO_PYOSYS --smtbmc PATH_TO_YOSYS_SMTBMC \
  --yices PATH_TO_YICES_SMT2 --z3 PATH_TO_Z3
python3 tools/cpu08-backlog7-qualification.py finish
```

Use disjoint `--select` patterns to execute independently prepared queries.
Preparation must finish before any worker starts; it must not run concurrently
with those workers. The retained compiler receipts and the immutable proof
driver describe actual-source recompilation and the eight exact arithmetic
proofs. Legal-retention covers and actual source mutations remain mandatory.
