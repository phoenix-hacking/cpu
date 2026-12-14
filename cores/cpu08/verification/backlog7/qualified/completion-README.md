# Completed CPU8 source-derived proof composition

The final checker is `python3 tools/cpu08-backlog7-formal-completion.py check`.
`self-test` rejects damaged proof inventories, source/model identities, commands,
outcomes, input observations and composition mappings. The final result and
proposed requirement row remain in this directory. The older formal, proof and
qualification drivers and README files are immutable derivation history; their
incomplete monolithic attempts are not the final qualification gate.

All 54 original obligations are preserved. Fifty accepted original proof
queries and 41 accepted operand/request partition queries retain their original
source fingerprints and exact commands. The original direct full-width
`safe_birth` query reached its 300-second timeout and is explicitly excluded.
A supplemental source-predicate partition completes the two remaining
consequences with six clauses for two newborn entries and three operands, four
clauses for all old/new identity pairs, and two exact equivalence theorems.
Thus 103 accepted queries plus the eight retained arithmetic proofs discharge
the original reset, all 22 inductive invariant conjuncts, all 12 consequences,
13 reset-reachable covers, three actual-source mutation counterexamples and
three unchanged-source repairs.

Each supplemental model changes only the sole generated assertion in the same
frozen production-derived SMT model. Full 64-bit data/tokens, 363-bit operations,
192-bit captured source-token vectors and all 32 register-file selection cases
are preserved. The six birth clauses reproduce the source's ordered writer
search, readiness, selected producer and exact captured value. The four identity
clauses preserve the complete operation, captured source identities and monotone
issued/launched/done state. Equivalence theorems compare their conjunctions with
the original compiled `safe_birth` and `stable_identity` signals; they also
validate packed-field mappings and priority. No state, input, service, delay or
fairness assumption changes.

The final scope remains the actual production backend with two circular entries,
both lanes, all five FU ports, four architectural names per integer/FP namespace
and six allocated lifetimes. Safety is inductive under arbitrary service delays.
Conditional progress uses the retained rank and response-arbiter lemmas under
explicit eventual FU/memory/retirement service and response retention. This is
not unrestricted geometry, token-wrap, ISA, physical area or timing signoff.

Every supplemental query records actual raw/archive identity immediately before
and after the solver subprocess. The final checker independently revalidates all
retained original and first-stage receipts through their frozen drivers. The
separate `proof-inputs` audit maps all 103 accepted commands and discloses the
original observation interval and restored-worktree metadata.

Replay the supplemental layer after restoring the immutable earlier evidence:

```
python3 tools/cpu08-backlog7-formal-completion.py prepare
python3 tools/cpu08-backlog7-formal-completion.py queries --select '*' \
  --yosys-pythonpath PATH_TO_PYOSYS --smtbmc PATH_TO_YOSYS_SMTBMC \
  --yices PATH_TO_YICES_SMT2 --z3 PATH_TO_Z3
python3 tools/cpu08-backlog7-formal-completion.py finish
python3 tools/cpu08-backlog7-formal-completion.py check
python3 tools/cpu08-backlog7-inputs.py record
```

Preparation writes only supplemental models and must finish before independently
selected query workers start. Portable review needs ordinary Python, retained
compressed models, logs and receipts, without BUILD files or installed solvers.
