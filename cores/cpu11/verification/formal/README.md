# CPU11 reduced formal qualification

This directory implements the bounded formal part of **CPU11-G001**. It elaborates
the repository's actual `cpu11_lsq`, `cpu11_backend`, and `cpu11_dcache` RTL with
small executable SystemVerilog environments. It does not replace those modules
with a software model. The SystemVerilog assertions and independent expected
byte/owner observations are checked by Yosys SMTBMC and native Yices 2.6.5.

A successful run writes `evidence.json`. That certificate is valid only when
`run.py --validate` can revalidate all current source inputs, tool identities,
generated models, successful solver logs, and concrete cover witnesses. A safety
result without its reachable covers, a timeout, contradictory assumptions, or an
unreached cover is a failure. The runner never converts simulation assertions into
a formal result.

## Reproduction

The pinned bootstrap targets CPython 3.12 on Linux x86-64. It installs official
binary wheels into the ignored local tool directory; no tool build is needed.

```sh
cores/cpu11/verification/formal/bootstrap.sh
python3 cores/cpu11/verification/formal/run.py --timeout 3600
python3 cores/cpu11/verification/formal/run.py --validate
python3 cores/cpu11/verification/formal/test_runner.py
```

Run one diagnosis with `--case forward-full`. Partial runs do not write the overall
qualification certificate. All cases run sequentially; `--timeout` bounds each
elaboration or solver invocation. Per-case products are kept under
`build/cpu11/formal/CASE/`: generated RTL, the SMT model, the elaboration log,
separate safety and cover logs, VCD cover traces, and a source-bound result record.
These transient products and downloaded tools stay out of Git, as required by the
repository contribution rules. Reproduction regenerates them from the committed
harnesses, tool pins, and actual RTL. SHA-256 binds the published summary to the
specific run products.

The fourteen runner tests consume a real completed case and check that stale
source/bound/model identities, modified logs, substituted safety/cover logs,
missing witnesses, and unsupported assertion lowering are rejected. A small
incremental solver query also checks SAT, UNSAT, model retrieval and orderly exit.
These orchestration tests are separate from the RTL proof cases.

The solver comes from the hash-pinned `yices-solver` binary wheel. Its version,
upstream revision, static-library versions and executable hash are recorded.
SMTBMC expands the emitted functions with `--unroll` before sending standard
SMT-LIB queries to the native solver. SMTBMC remains responsible for bounded
unrolling, assumption checks, assertions, cover search, and witness generation;
there is no custom solver protocol adapter or hardware model in Python.

## Checked configurations and assumptions

`cases.json` is the finite, reviewed case inventory. Every case requires one
successful safety run and **four distinct reached cover statements**. Bounds are
the SMTBMC transition-system step limits, including initial/reset and the sampled
assertion state. They are finite proof bounds, not wall-clock limits or an
induction theorem.

| Case | Actual RTL configuration | Bound | Safety observations and reachable interactions |
|---|---|---:|---|
| `forward-full` | LSQ: four owners, two Store Set entries | 16 | An older full-word store, a newer halfword store at byte offset two, a load, and an excluded younger store. Check every trace byte's youngest legal producer, forwarding mask, and full result. Covers alias/nonalias execution, completion, and distinct source data. |
| `forward-partial-swapped` | Same LSQ; first two physical slots swapped | 16 | The oldest store covers bytes zero through three; the newer halfword covers bytes two and three when it aliases. Uncovered bytes come from the provider. This also checks that physical slot order cannot replace token age. |
| `replay-readers` | LSQ: three owners, two Store Set entries | 24 | Two retained speculative readers, a late older store, and a subsequent same-line snoop. Check oldest contaminated token, PC, related-store identity, and replay alongside a held result. |
| `replay-faulted-readers` | Same reduced LSQ; both load translations fault | 24 | Faulted entries remain live while the store resolves and the snoop arrives. Check that these nonreaders never become replay victims; covers require both fault translations and both repair-trigger opportunities. |
| `retire-oldest-cutoff` | Backend: four entries, width two, 33 integer and 33 FP registers | 16 | Arbitrary replay and commit readiness with real ALU issue/completion handshakes. Replay selects the oldest live token. Check retirement suppression, inclusive redirect identity, and removal of every victim after the edge. |
| `retire-newest-cutoff` | Same backend | 16 | Replay selects the newest live token, preserving older survivors. Covers require completed-head/replay coincidence, multiple live owners, normal retirement, and replay/result coincidence. |
| `cache-context-invalidation` | Cache: three consumers, two lines, two MSHRs | 28 | Two same-word consumers merge, context invalidation advances the generation, and a new consumer requests the same word. Arbitrary old-consumer kill mask and response stalls. Check each surviving response's owner, ID and generation-specific data, at-most-once delivery, bounded occupancy, and lower-transport retention. |
| `cache-coherence-snoop` | Same cache; a same-line snoop advances the generation | 28 | The same ownership properties across coherence invalidation. Covers require current-generation completion, all old consumers killed while physical work remains, an actual merge with surviving delivery, and a held output. |

The harnesses assert a joint cold reset for the initial step and then release it.
They do not exercise asynchronous warm reset. Tokens are the explicit nonzero
dynamic owners allocated by each harness; token wrap is outside these reduced
cases. The forwarding harness keeps symbolic data and alias selection stable for
the transaction lifetime; store widths and offsets are the fixed shapes listed
above. The arbitrary data and alias choice are an
arbitrary choice of those values, not a simulation seed. Its translations and read
responses complete with a one-cycle provider delay; its stores are never at the
head and therefore cannot publish a write.

The replay harness uses blind speculation, stable arbitrary memory data, and an
arbitrary two-bit delay for the older store's address readiness. It deliberately
retains the reader owners and holds the result interface so that a late physical
ordering observation remains eligible. The translation provider echoes the
specified address; the fault configuration returns faults for both loads.

The backend harness continually offers independent destination-free ALU operations
and services the actual issue/result interfaces. It varies replay and commit
readiness every cycle. It proves the replay/retirement boundary for this executable
backend configuration; it is not a proof of all instruction execution semantics or
every branch/exception priority combination.

The cache provider accepts at most one physical transaction and returns its
captured data after five delay cycles. Invalidation occurs after the initial
physical request is accepted, so the old response carries the old word even when
it returns after the generation change. Both data words and the two-bit kill mask
are arbitrary stable values. Output readiness is unconstrained on every cycle.
Safety therefore permits indefinitely stalled consumers; covers separately show
that delivery and the specified races can occur. No fairness premise is needed
to prove the bounded safety assertions.

## Frontend adaptation and source binding

The formal frontend supports the functional SystemVerilog used by these modules,
but rejects their existing nonoverlapping concurrent assertion spelling. The
runner creates a build-local copy and lowers only the reviewed form
`@(posedge clk_i) disable iff(!rst_ni) A |=> B` into the same clocked check of
`$past(A)` and current `B`, qualified by past/current reset and a valid past sample.
`$stable(x)` becomes `x == $past(x)`. All immediate assertions remain present. The runner requires exact
inventories (LSQ: three statements, cache: two, backend: one generated statement)
and rejects an unknown form or count. The certificate records the original source
hash, exact substitutions, and the resulting copy's hash. This equivalence applies
to the harnesses' two-state, single-clock, reset-qualified sampled semantics.

Bounded memories are mapped to registers before normal Yosys optimization. This
exposes constant fields in the reduced owner configurations to the optimizer;
it does not substitute a manually authored transition system. `async2sync`
converts the sampled check cells for SMT emission under the stated single-clock
reset model. SMTBMC checks assumption consistency (`--presat`) at each safety step
and runs a separate cover search. Every expected cover must appear in the emitted
model and have a solver-produced trace.

Slang's `--allow-use-before-declare` compatibility option accepts the backend's
existing observation block, which references module state declared later in that
same module. That option does not move or replace declarations or statements.

The frontend also lacks runtime `repeat` lowering. The one backend statement
`repeat(retire_number) head_d=next_slot(head_d)` becomes a `WIDTH`-iteration loop
whose body executes only while its index is below `retire_number`. An additional
assertion proves `0 <= retire_number <= WIDTH` at that point; the bound is never
assumed. Under that checked bound, both spellings call the identical function the
same number of times in the same order. The exact substitution is recorded beside
the assertion substitutions, and a changed inventory is rejected. All other
functional RTL remains unchanged.

## Scope

These results qualify the listed finite configurations and the two CPU11-G001
interaction families. The LSQ production/replay checks, backend replay-before-
retirement checks, and cache consumer/transport checks are separate interface
proofs. They do not establish an unbounded or monolithic theorem for the complete
core, arbitrary owner populations, all coherence traffic, all reset sequences,
or universal RVWMO compliance. Legal width/offset combinations beyond the listed
formal shapes belong to the separately checked simulation matrix. The full
simulation, ownership matrices, ISA
comparisons and coherent software remain separate evidence.

Primary tool documentation: [Yosys SMTBMC](https://yosyshq.readthedocs.io/projects/yosys/en/latest/cmd/write_smt2.html),
[YoWASP Yosys distribution](https://github.com/YoWASP/yosys),
[Slang frontend](https://yosyshq.readthedocs.io/projects/yosys/en/latest/cmd/read_slang.html),
and [Yices](https://yices.csl.sri.com/doc/).
