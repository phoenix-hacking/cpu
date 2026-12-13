# CPU8 backlog2: finite backend interaction closure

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
| CPU08-V001 | Five older ports × five younger ports × old/young-first completion × 0/1/8 added head wait | 135 |
| CPU08-V002 | Seven writer classes × all three source slots × source timing and wait state | 231 |
| CPU08-V004 | Integer/FP × committed/pending predecessor × all eight source-alias masks × overwrite before/after gate completion | 64 |
| CPU08-V007 | All 31 nonempty result-port sets × all five arbiter starts × every sign assignment within the set | 1,210 |
| CPU08-V008 | Older port × killed port/state × coincident offered allocation × legal competing older/younger response | 336 |

**Total: 1,976 backend cells.**

V001 excludes young-first serial service: the backend cannot issue a younger
serial operation until it reaches the head. Each other order is driven through
accepted external tagged requests, and the ledger checks architectural order.

V002 writer classes are integer ALU, MDU, FP-to-integer, integer serial result,
FP arithmetic, FP serial result, and control/link. Source states are producer not
yet accepted by a unit, accepted/incomplete, same-edge broadcast, completed,
same-edge retirement, after retirement, and a committed-only control. The first
two states cross 0/1/8 extra waiting cycles; the remaining states have no pending
wait dimension. All source values differ from the older committed bits.

V004 covers both a ready captured source and a source initially pending on an
older producer. In the latter case, an actual younger same-name writer offer must
stall under CPU8's WAW rule until that predecessor retires. Other source slots
wait on an independent gate; the all-three-aliased case uses held issue instead.
The reader's saved value survives either overwrite completion order.

V008 killed states are operand-waiting, held/unaccepted issue, accepted/incomplete,
and completed. A younger serial operation can only occupy the waiting state;
it cannot become a held/accepted/completed serial request before the older branch
retires. One result port cannot offer two owners simultaneously, and an unissued
or already completed owner cannot offer a second live response. These structural
exclusions define the 336 cells. The controlled branch uses ALU0; all five older
and killed port classes are otherwise exercised. Each cell checks the surviving
older owner, killed side-effect absence, rejected redirect-edge allocation, late
response drainage when present, and subsequent name/unit reuse.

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
python3 tools/cpu08-10-backlog2.py run --cpu 8 --jobs 2
python3 tools/cpu08-10-backlog2.py check --cpu 8
python3 tools/cpu08-10-test-backlog2.py
```

The earlier `verification/backlog` campaign and its RTL/source inventories remain
unchanged. Its checker is still an independent gate. Every unlisted requirement
retains its previous status.
