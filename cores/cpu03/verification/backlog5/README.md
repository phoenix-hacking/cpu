# CPU3 reduced cache proofs and original graduation closure

CPU03-G008 is discharged by an actual-source, two-line, writable direct-mapped
cache proof. CPU03-G007 additionally requires every unchanged V001–V012 and
G001–G006 row, including the inherited architectural/native-UVM suites, all
implemented M/C forms, cache/error/fence interactions, reset replay, checker
negatives and controlled mechanism measurements.

The production `cpu03_cache` is elaborated with `LINES=2` and `READ_ONLY=0`.
Each line remains 16 bytes with four independently timed 32-bit bus beats.
The only source addition is a read-only monitor and proof output ports. No
production transition is replaced. External requests, byte masks, response
data, errors and stalls are explicit symbolic top-level inputs. The formal
model uses the implemented single-owner, noninterleaved response protocol;
it does not claim support for interleaved outstanding bursts.

## Inductive properties

| Property | Independent evidence |
|---|---|
| Tag and request identity | Accepted address/data/mask/write/cacheability are retained; valid tags match complete installations; dirty implies valid |
| Refill completeness | Received-beat prefix and independently assembled buffer match the phase; a line cannot install before all four beats; errors preserve the old line |
| Dirty victim preservation | Writeback payload remains the selected valid dirty line; failed writeback preserves its data, tag, valid and dirty state |
| Byte-mask conservation | An independent byte array updates only selected store lanes and complete refill bytes; every valid cached byte equals that array |
| Bus ownership and stalls | Exactly one accepted bus owner exists in response states; no second issue or unowned response; held request and response payloads stay stable |

The byte theorem explicitly depends on the separately proved tag/owner and
refill-prefix theorems. The portable checker requires those proof records to
precede their use as lemmas. No desired byte result is assumed.

A strict integer ranking function proves request-to-response progress when
each presented bus request is accepted by its fourth opportunity and each owned
response arrives by its fourth opportunity. The rank includes every remaining
writeback/refill beat and both maintenance lines; it starts at no more than 68
and decreases on every active service step. Response consumers may retain a
completed response indefinitely; the safety theorem keeps that payload stable.

## Witnesses and checker validation

Fifteen separate finite SAT queries provide reset-reachable witnesses for reset
exit, hit/miss, complete installation, refill error, dirty writeback/error,
partial-byte hit, maintenance scan/completion, uncached ownership, held response,
both fairness premises and second-line maintenance. These finite covers are
separate from the unbounded temporal-induction results.

Two isolated changes to actual RTL install a line one beat early and ignore a
store's byte mask. The corresponding independent monitor finds a counterexample
in each case. The restored source then passes the byte-conservation theorem
again. All 24 planned proof/cover/mutation/repair records are retained with
commands, exact source hashes, tool identity, symbolic input inventory and raw
solver output.

The already executed M/C/redirect/cache/reset interaction campaigns are reused
through their current-source archives. Their original validators run again in
the root historical publication gate. No passing ISA simulation is promoted to
a formal ISA proof, and no physical timing/signoff claim is made.

```sh
python3 tools/cpu01-04-backlog5-formal.py run --cpu 3 --yosys-pythonpath /path/to/pyosys
python3 tools/cpu01-04-backlog5-formal.py check --cpu 3
python3 tools/cpu01-04-backlog5-formal.py self-test --cpu 3
python3 tools/cpu01-04-backlog5.py check --cpu 3
```

Execution uses native `pyosys==0.71.post40` with `read_slang`. Archive checking
requires Python and committed files only.
