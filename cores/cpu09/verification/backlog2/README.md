# CPU9 backlog2: finite backend interaction closure

This campaign addresses the existing requirement IDs below without changing their
wording. `results.json` is the source-bound execution record. The successful raw
log contains one marker only after that cell's independent checks and final
surviving-work drain have passed. The validator compares those markers with a
separately enumerated exact cell set; ordinary scenario banners earn no cells.

This is **backend-interface evidence**, plus a real frontend/execution-unit
retention supplement. It does not close full-core ISA/platform regression,
external firmware or Linux, reduced formal safety/liveness, or stage graduation.
The production RTL is unchanged. Expected observation-corruption failures are
checker controls, not discovered implementation defects or failure/repair claims.

## Independent checks and interface scope

The SystemVerilog ledger derives sources from accepted program order and keeps
independent committed integer/FP values. It checks allocation prefixes, exact
source tokens and values on issue, durable completion before consumption,
round-robin result grants, ordered retirement, every architectural register after
every checked edge, and the exact accepted-minus-retired-minus-killed population.
CPU10 additionally reconstructs speculative/committed physical maps and the full
free/owned partition, independently predicts the lowest free allocation and stale
destination, and protects each captured physical source until its consumer leaves.
No DUT internal state is forced and no RTL execution function supplies an expected
answer. Opaque execution response values distinguish versions independently of
arithmetic; the dedicated supplement executes actual ADDI, MUL, FADD.D and LD.

The synthetic execution boundary may accept several tagged jobs on a port and
return them with controlled latency and order. This deliberately stresses the
backend's tagged interface beyond the throughput of the integrated one-result
execution units. Those cells are observations of the backend contract, not claims
that the physical MDU can execute two divides concurrently. Actual execution-unit
request blocking and result retention are checked separately below.

All runs use eight queue entries. CPU10 uses 36 integer and 36 FP locations, leaving
four spare locations per namespace. Timing bins are immediate, one extra cycle,
and multiple cycles (eight), with checks on every intervening edge. These finite
stutter representatives are not an arbitrary-delay formal proof; G008 remains open.

## Closed scenario matrices

| ID | Explicit measured dimensions | Cells |
|---|---|---:|
| CPU09-V001 | One through four pending versions × every consumer gap × every completion permutation × source slot × held/streaming commit | 912 |
| CPU09-V002 | Seven writer classes × all source slots × producer/broadcast/retire timing and wait states | 231 |
| CPU09-V004 | Fanout one through seven × every nonempty three-source match mask × fresh/reused physical ROB slot | 98 |
| CPU09-V005 | Every nonempty producer set × all arbiter starts × no squash or squash at every grant boundary | 501 |
| CPU09-V007 | Integer/FP × lane-zero destination 0/5 × lane-one destination 0/5/6 × four RAW/WAR read patterns × 0/1/2/full queue space × offered width | 384 |

**Total: 2,126 backend cells.**

V001 includes consumers before the first writer, between every adjacent pair,
and after the final writer, with a separate final consumer in every cell. Values
of successive versions differ. Every permutation is exercised with commit held
and with commit enabled as completed older work becomes available. WAW follows
from repeated destinations, RAW from consumers, and WAR from later overwrite of
a value already selected by a consumer. Commit remains an ordered prefix.

V002 uses the same seven writer classes and seven timing states documented in
CPU8's corresponding matrix: unaccepted, accepted/incomplete, same broadcast
edge, completed, retirement edge, retired, and committed-only. Pending states
cross additional waits 0/1/8. The independent ledger checks the actual source
value/tag contract, not a DUT ready bit copied into an expectation.

V004 reaches the complete seven-consumer capacity of the eight-entry ROB. All
three source slots and every multiple-source combination match a single producer.
In reuse cases, a flush resets the physical head before the killed producer is
allocated; a later flush reuses that exact physical slot with a distinct accepted
lifetime. The old response wakes none of the current producer's station operands;
the real current broadcast wakes every matching operand at every station age.

V005 includes every legal full-flush cut. Nonserial producer sets permit a cut
before the first accepted result, between grants, or after the last grant. An
accepted serial head cannot be externally flushed, even after completion:
CPU09_UNSAFE_EXTERNAL_FLUSH enforces that non-speculative boundary. For sets
containing serial service, the no-squash cases remain, and squash cases enable
ordered retirement and require the serial token to have actually retired before
flush. If the serial result has zero-based grant rank r, an in-loop cut after c
grants requires c >= r+2: completion cannot retire on its acceptance edge, and
flush on the immediately following edge would suppress retirement. After the
last grant, a separate no-response edge retires serial service before flush.

The exact count is 310 nonserial cells + 80 serial/no-squash cells + 111 legal
serial/squash cells = 501. The excluded early serial cuts violate the supported
external-flush contract and are not measured hits. This boundary was independently
reviewed against the RTL assertion and edge ordering. Losing responses remain
presented; killed ones later drain as stale. Every continuously pending response
wins within five grants in the finite measured set.

V007's reservation storage is the ROB itself: there is no separately sized RS
whose independent exhaustion could be measured. Destination combinations exercise
all RAW/WAW/WAR patterns, both bundle lanes, immutable x0 and writable f0. Capacity
zero/one/two/full gives accepted prefixes zero/one/two; no rejected lane may change
maps or be issued.

## Production execution-output retention

Every stage separately compiles its own production `cpu08_frontend`, ALU pair,
iterative MDU, FP execution unit, and serial load path. An independent read-only
memory responder supplies NOP fetch data and a distinguishable LD value. A cell
executes every nonempty subset of the five outputs, every round-robin starting
port, every positive/negative result-sign assignment for that subset, and added
output holds of 0, 1, or 8 cycles: **3,630 cells per stage**.

Before granting responses one by one, the checker saves each full production
result. It continuously compares value, owner token, next PC, flags, fault and
memory metadata while that response loses arbitration. A second request offered
to the occupied unit must remain blocked. The winner disappears exactly once;
all losers stay stable. Reset between cells applies jointly to the frontend and
its memory responder; no committed store is discarded because this supplement
performs only loads and instruction reads. This decomposes the contract cleanly:
the backend matrix checks all actual arbiter choices, and the unit supplement
checks actual RTL retention under those ready sequences.

## Archive and negative controls

The three deliberate observation changes must fail before any cell is counted:

| Observation changed | Exclusive required diagnostic |
|---|---|
| First consumer operand | `B2_OPERAND` |
| First retired value | `B2_RETIRE` |
| First retained production-unit result | `B2_FU_HOLD` |

Each negative requires exit 1, exactly one intended fatal, exactly its matching
source-location `$stop`, and no successful/coverage marker. Extra timestamped or
untimestamped errors, an unrelated assertion, timeout, or pass banner are rejected.
The positive run must finish normally with no errors and match both exact matrices.

Build/run receipts bind the complete current source set, compiler version, fixed
top/source/configuration command, binary SHA-256, raw build/run logs and expected
outcomes. The artifact inventory is exact. Stage test sources are self-contained:
CPU9/10 never compile a CPU8 source path. The shared reviewed Python generator
emits byte-identical helpers into each stage; the validator checks that identity.
The standalone archive checker needs only Python and the checked-in sources/logs,
not the simulator or build directory.

```sh
python3 tools/cpu08-10-backlog2.py run --cpu 9 --jobs 2
python3 tools/cpu08-10-backlog2.py check --cpu 9
python3 tools/cpu08-10-test-backlog2.py
```

The earlier `verification/backlog` campaign and its RTL/source inventories remain
unchanged. Its checker is still an independent gate. Every unlisted requirement
retains its previous status.
