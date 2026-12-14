# CPU6 reduced coherence proof

The proof compiles the actual local `cpu06_fabric` and both actual `cpu06_l1`
modules. Each private cache has two entries and the environment addresses two
distinct 16-byte lines. Requests may read or write either 64-bit word, with
arbitrary data and every byte-mask combination. Requests, response acceptance,
and snoop pauses are independent symbolic top-level inputs. Initial memory is
zero; subsequent newest values come from accepted write bytes in an independent
ghost model. Line/data response values are never used as the expected oracle.

The controller's single outstanding transaction is retained. The reduced model
does not add concurrent transactions, cache-index aliases, DMA, quiescing, or
atomic opcodes; their implemented behaviors remain covered by the existing
stage simulation and adversarial archives. The production L2 is replaced at
its normal transaction boundary by an explicit four-word sequential memory
contract with unique matching responses. This is a compositional coherence
proof, not a proof of a replacement abstract cache protocol. Production L2
semantics are separately qualified in CPU5 and the actual CPU6 integration
regressions; the physical memories and both caches remain in the Linux runs.

## Inductive obligations

Assertions prove single-writer/multiple-reader permissions, legal MSI states,
newest values in every valid private line, preservation of unchanged store
bytes, current dirty data returned by interventions, matching request/response
ownership, response identity, old/new values at serialization, and valid
installation only after the required peer transition. Supporting invariants
bind outstanding L1 commands, response records, saved owner metadata, partial
writebacks and abstract memory ownership to the actual production state.
These supporting invariants are asserted and proved; they are not assumptions.

Progress is conditional on each response consumer and snoop endpoint refusing
service for at most two consecutive opportunities. The memory contract supplies
a response within three service opportunities. An explicit natural-valued rank
is at most 160, strictly decreases while an accepted transaction remains owned,
and reaches an accepted response. The result covers accepted transactions under
these bounds; it makes no unconditional progress or unbounded-memory-delay
claim. Arbitrary request data and masks remain symbolic in the universal proof.

Reset-base and temporal-induction results are separate records. Ten
reset-reachable cover traces demonstrate both harts, dirty intervention,
invalidation, private/peer hits, partial stores and both kinds of backpressure.
Only witness and negative runs enable the deterministic `BACKLOG5_WITNESS`
stimulus. Universal safety/progress and repaired proofs never enable it.
Three actual production-source mutations create an early ownership grant,
stale dirty-data transfer, and stuck snoop response. Each must produce an
assertion counterexample; restored production RTL must prove again.

## Recheck and reproduce

The portable checks need Python only:

```sh
python3 tools/cpu06-backlog5-formal.py check
python3 tools/cpu06-backlog5-formal.py self-test
```

To execute the formal campaign again, put Yices 2.6.5 and `yosys-smtbmc` on PATH,
provide the directory containing `pyosys` 0.71.post40, and run:

```sh
python3 tools/cpu06-backlog5-formal.py run --yosys-pythonpath /path/to/pyosys-parent
```

The manifest binds every production and observer source, exact generated model,
proof command, raw tool log, cover and counterexample waveform. It rejects
missing symbolic inputs, incomplete proof inventories, failed proofs, changed
source hashes, and lost witness traces. Earlier test and adversarial archives
remain unchanged and are independently rechecked by the final publication gate.
