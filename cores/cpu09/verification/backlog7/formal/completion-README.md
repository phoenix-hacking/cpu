# CPU9 exact proof completion

`tools/cpu09-backlog7-formal-completion.py` is the authoritative final checker.
The original source harness, compiler scripts, source fingerprints, SMT models,
and accepted solver receipts remain immutable. A solver timeout, `unknown`, or
EOF is incomplete evidence and cannot close an obligation. The final record
must compose an accepted proof route for every one of the57 original obligations.

The completion tool can rerun the identical original model with a longer solver
budget. It can also normalize six compiled32-bit modulo-five expressions in the
arbitrary-state step model. Before any normalized query is accepted, six separate
queries on the original model must prove each actual operand has zero upper28
bits under the exact original current-state invariant. A separate unsatisfiable
SMT query proves signed and unsigned32-bit remainder equal the zero-extended
four-bit unsigned remainder for every four-bit operand. Exact regeneration checks
that only those six expressions change. No width is removed from a token,
instruction, operand value, register file, memory value, or result response.

If a complete observer remains expensive, the projector decomposes its actual
compiled one-bit AND/conditional accumulator into exhaustive clauses. Operand
retention and delivery instead use the explicit twelve-member Cartesian product
of two old entries, two new entries and three operand positions, retaining every
full-width field and the nonfault matching-response condition. Ordinary
Boolean conditions, including the full held-payload/live-owner existential,
remain unchanged leaves. Every clause uses the entire original current invariant,
transition logic and input freedom. A separate solver query must prove that the
conjunction of every clause equals the original named SystemVerilog observer.
The final validator permits no missing clause or equivalence theorem, and adds
no postcondition assumption. Normalized and partitioned queries retain the
literal-true initial predicate required by the original checker.

Reset, nonvacuity covers, actual RTL mutation counterexamples and unchanged-source
repair obligations retain their original models and independent observers. Every
accepted solver input is hashed before and after execution, compared against its
deterministically regenerated archive, and bound to exact command, source and log
fingerprints. The result inventories accepted proofs separately from unaccepted
exploratory runs. The original scope and explicit fair-service assumptions in
`README.md` remain unchanged; this completion does not widen the hardware claim.

Original queries, range/equivalence certificates and reachability retries use
the original fingerprinted Yices2.6.5 binary. Payload partitions use Z3 4.15.4
with the QF_BV logic and full unrolling. The driver pins the actual Z3 executable
SHA-256 and version, verifies both executable resolutions in the controlled PATH,
and hashes all tools before and after each certificate query. The final checker
accepts only these exact solver/runner routes, without needing installed solvers.

Run selected certificates with `python3 tools/cpu09-backlog7-formal-completion.py
queries --select 'arithmetic,bound-*,normalized-*' --jobs 2`. `finish` only writes
results and the proposed G008 row after the entire original obligation inventory
validates. `check` and `self-test` revalidate archived evidence without rerunning
accepted solver campaigns.
