# CPU5 reduced formal qualification

The harnesses observe exact production RTL. They insert read-only ports,
independent temporal monitors and explicit formal assertions; no production
logic is rewritten in a positive model. An isolated mutant changes one named
production statement. The archive checker reconstructs every model from current
production sources plus its declared observer and rejects additional changes.

## Model and property inventory

| Target | Model | Properties |
|---|---|---|
| CSR | Actual full CSR state and all 16 PMP lock registers | Locked configuration/address preservation including a locked TOR successor; exact M/S trap stack, PC/cause/value capture and return restoration; denied CSR writes cannot alter protected architectural state. |
| Cache/atomics | Actual L2 with two 128-bit lines; full addresses, operands, transaction IDs, byte masks, LR/SC reservation and all W/D AMO operators | One client owner, request/response stability, response identity, independently computed old/new atomic data and byte writes, conditional SC success and reservation lifetime, dirty victim preservation on writeback failure. |
| Translation | Actual 8-entry ITLB plus 8-entry DTLB, three-level Sv39 walker and actual PMP helper | Walk ownership, PMP denial cannot issue a read, all-entry fence invalidation, stale/same-cycle-fence response drain/restart, only eligible current-epoch leaves install, precise invalid/permission/error outcomes, stable held result. |
| PMP | Actual 16-slot implementation with slots 2–15 disabled; two arbitrary full-width active entries | Equivalence to an independent inclusive-last-byte range reference for OFF/TOR/NA4/NAPOT, first-overlap priority, partial overlap, lock/M privilege and read/write/execute permission, zero length and physical-address overflow. |
| Oldest fault/retirement | Actual CPU5 engine and compressed decoder; unpaired, unpredicted CPU5 configuration | Single retirement order and original PC; exact commit event; data/translation/illegal-compressed/interrupt fault transition; precise oldest trap PC/order/cause/value without register/FP/store effects; reservation clear, speculation clear and x0 preservation. |

The independent PMP reference computes NAPOT span from the lowest zero in the
encoded address, while production counts trailing ones. The atomic reference
uses direct 32/64-bit signed and unsigned expressions and byte placement; it
calls no production atomic operator helper.

The engine's integer execution, floating-point execution, CSR, MMU and PMP
helper outputs are conservative symbolic cutpoints. The frontend creates real
`$anyseq` cells, and both emitted SMT metadata and frontend counts must retain
at least 15 such outputs. The actual compressed decoder remains in the model
because a combinational decode must remain stable when its instruction is held.
No result, permission, fault or CSR transition is assumed correct at a cutpoint.
The full CSR/MMU/PMP modules are independently proved above, while complete
instruction semantics and FP correctness are qualified by the independent core
simulation suites. This control proof makes no standalone claim that an opaque
execution output computes an ISA result correctly.

Safety queries use induction plus a reset-grounded base case. The PMP model is
combinational and exhaustively checked for its stated two-active-entry scope.
`SYNTHESIS` disables pre-existing simulation assertions; the independent
observers explicitly restate the properties being proved. All production input
ports remain symbolic and the archive requires their emitted SMT declarations.
The checker rejects a bounded pass substituted for a temporal induction pass.

## Environment and progress

The first sampled clock is reset. Later reset values are arbitrary. A returned
cache memory response must belong to the single currently awaited transaction
and cannot claim an SC result: external memory is a byte/data endpoint, while
reservation ownership belongs to this L2. Data and error bits remain arbitrary.
CPU5 ties off pairing/prediction in its real wrapper; those same ties are the
only engine configuration assumptions. The two-entry PMP reduction is explicit
and is not presented as a proof of every sixteen-active-entry configuration.

Only progress models add fairness. A continuously presented external cache or
walker request is accepted by its third stalled opportunity, and an awaited
external response arrives by its third opportunity. Cache response consumption
has the same bound. Cache progress excludes a concurrent flush, and walker
progress excludes another fence during an owned translation. All these limits
are visible `assume` statements in the retained observers; they are absent from
unconditional safety queries.

Under those conditions, cache ownership completes before its age exceeds 31
clocks and a translation produces its result before age exceeds 25 clocks.
The progress assertion includes already proved state/owner correspondence and
bounded wait-counter invariants. Induction proves the bound for arbitrary
transaction sequences, and reset-grounded base queries span 38/32 clocks.
Repeated destructive interference or an endpoint that never responds cannot
have an unconditional progress guarantee.

SC success is conditional on a preceding surviving reservation for exactly the
same address and width, with no simultaneous reservation clear. The cache
proof checks this exact predicate; the request either completes with the
correct success or failure result under memory fairness. Software LR/SC forward
progress additionally needs a legal constrained LR/SC sequence, accesses to a
supported reservation region, and an eventual interval without conflicting
writes, reservation clears, traps or fences. The proof does not promise that
SC must succeed while an environment continually invalidates its reservation.

## Nonvacuity, corruption and repair

The archive requires 42 individually named premises: 10 CSR, 11 cache, 9
walker, 4 PMP and 8 engine witnesses. Each sequential cover is gated by the
observed reset; unconstrained initial witness register values cannot satisfy
it. A separate VCD retains each reachable case. Inputs and payloads remain
symbolic, and a cover alone never counts as a safety proof.

Five isolated RTL corruptions must produce a concrete counterexample at their
specific independent property: unconditional SC success, corrupted trap stack
MPIE, stale walker response accepted across an epoch, bypassed PMP permission,
and a missing architectural trap flag. Each is followed by a production-source
replay of the same selected assertion through the same bound. Expected negative
runs contribute no functional coverage. Prior source-bound controls for word
sign extension, stale TLB permission and an actual FP rounding-bit RTL mutation
are also revalidated by `cpu05-backlog3-controls.py`.

## Reproduction and artifact validation

The recorded frontend is `pyosys==0.71.post40` (Yosys 0.71+40 with built-in
`read_slang`) and the solver is `yices-solver==2.6.5.post24` (Yices 2.6.5).
The pinned `yosys-smtbmc` driver consumes the emitted SMT-LIB models. Set paths
explicitly when those packages are installed elsewhere:

```sh
python3 tools/cpu05-backlog5-proof.py run \
  --frontend /path/to/python-package-root \
  --smtbmc /path/to/yosys-smtbmc \
  --yices /path/to/yices-smt2
python3 tools/cpu05-backlog5-proof.py check
python3 tools/cpu05-backlog5-proof.py self-test
```

`run --target csr` (or `l2`, `mmu`, `pmp`, `engine`) runs one independent target;
`assemble` qualifies all five completed archives. `check` and `self-test` need
Python and committed files only. Exact source/model/log/VCD hashes, frontend
commands, solver commands, required modes, bounds, exits, named cover lines,
symbolic input/cutpoint metadata and mutant/repair outcomes are all checked.
These are reduced functional proofs; physical timing, area and an exhaustive
formal proof of floating-point numerical arithmetic are outside this claim.
