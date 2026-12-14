# Actual solver input provenance

`python3 tools/cpu08-backlog7-inputs.py check` validates the relationship between
archived models and the raw files consumed by each accepted solver query. It is
corroborating evidence for `../qualified/results.json`; it does not close a
requirement independently.

The retained first observation, `during-execution.json`, was made after 39
original query receipts existed. It is explicitly a during-execution record,
not a claimed pre-execution observation for those earlier queries. The original
raw files remained at `/tmp/cpu-ten-opens-04fb`; after all 50 accepted original
queries completed, `original-final-observation.json` recorded their hashes,
lengths, modification times and change times there. All 20 model records are
identical across that observed interval.

The final qualification resumed in a separate worktree. Its raw files were
restored by decompressing the immutable archived models. The final audit records
this worktree's observation separately, with its own location and filesystem
metadata. No restored file timestamp is represented as an original execution
timestamp. Each of the 53 accepted partition/equivalence queries also has its own immediate before/after
observations, recorded by the qualification driver around the actual solver
subprocess. All 103 accepted query mappings require the exact archived digest, input path,
command, solver receipt and log hash.

Portable review uses the retained observations and compressed models; it does
not require the original worktree, a BUILD directory or installed solvers. A
fresh original campaign may use `observe` during its execution and
`observe-original-final` after its accepted original queries complete. Both
commands refuse to overwrite retained historical observations. After the final
qualified campaign succeeds, `record` binds the observations and all accepted
query mappings. `self-test` rejects damaged timing claims, bytes, commands,
receipts and inventories.
