# CPU10 backlog2: finite backend interaction closure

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
| CPU10-V001 | One through four pending mappings × every consumer gap × every completion permutation × source slot × held/streaming commit | 912 |
| CPU10-V002 | Integer/FP × lane destination combinations including zero × all read-alias patterns × queue space × offered width | 384 |
| CPU10-V003 | Namespace × exact free counts 0/1/2/4 × zero/one/two retirements × concurrent completion × offered width | 72 |
| CPU10-V004 | Every nonempty result-port set × arbiter start × each producer in the set × consumer before/on/after accepted writeback | 1,200 |
| CPU10-V010 | Namespace × ALU/MDU/FP/serial consumer × current/noncurrent source × 0/1/8 delayed cycles × survive/squash | 96 |
| CPU10-V011 | Integer/FP × copy fanout one/two/three × every overwrite order × normal completion/recovery | 36 |

**Total: 2,700 backend cells.**

V001 follows real allocated physical indices, not the illustrative p5/p40/p41
numbers in the lesson. Each allocation, stale destination, captured physical
source and release is checked. Four outstanding mappings exhaust the four spare
locations of the 36-location configuration. Every completion permutation is
crossed with held and streaming retirement, and consumer positions before,
between and after the writers.

V002 has both lanes checked independently, including lane-zero or lane-one x0,
both x0, and writable f0. The same accepted-prefix oracle used for resource checks
requires all rejected instructions to leave maps and physical ownership unchanged.

V003 reaches zero/one/two/four free locations while at most four of eight queue
entries are occupied. Reclamation and allocation occur on the same actual edge.
A simultaneous result completion is independently crossed where an incomplete
live producer remains. More retirements than live allocations, completion without
an incomplete owner, and retirement in the full-free/no-live-writer state are
structurally absent; they do not become synthetic hits. The full free/owned
partition is checked after every transition and after draining.

V004 has one durable PRF write port and no separately configurable bypass mode.
The three implemented delivery paths are an already waiting consumer selected
after accepted writeback, a consumer renamed on that writeback edge, and a later
consumer. Every port-conflict set and target producer is exercised; the ledger
rejects consumption before durable completion and stale PRF values.

V010 keeps an old physical value protected while a later same-name value makes
it noncurrent (or a different-name control leaves it current). Arithmetic consumers exercise all three source slots; serial consumers carry
real SD/FSD metadata, with x0 as the address source and the old integer/FP value
specifically in store-data slot one.
The consumer either survives and retires or is killed by an older branch. Each
intervening cycle checks the old location's ownership and recoverable bits.

V011 checks the enabled baseline, ordinary copying: each destination receives
its own distinct physical location even when values are equal, then every order
of overwriting the copies is tested with and without branch recovery. Move
elimination and checkpoint slots remain disabled; alias-reference fanout and
checkpoint-slot wrap are inapplicable optional-feature dimensions, not claimed
executed cells. Source/destination identity and copy value behavior are checked at
the backend boundary. Twelve additional actual execution-unit cases run legal
ADDI-zero and FSGNJ.D copies over both sign patterns and 0/1/8 held cycles,
checking exact source bits, owner, flags and result retention. This remains
separate from a complete ISA qualification suite.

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

The four deliberate observation changes must fail before any cell is counted:

| Observation changed | Exclusive required diagnostic |
|---|---|
| First consumer operand | `B2_OPERAND` |
| First retired value | `B2_RETIRE` |
| First retained production-unit result | `B2_FU_HOLD` |
| An owned physical destination appears free | `B2_PHYSICAL` |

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
python3 tools/cpu08-10-backlog2.py run --cpu 10 --jobs 2
python3 tools/cpu08-10-backlog2.py check --cpu 10
python3 tools/cpu08-10-test-backlog2.py
```

The earlier `verification/backlog` campaign and its RTL/source inventories remain
unchanged. Its checker is still an independent gate. Every unlisted requirement
retains its previous status.
