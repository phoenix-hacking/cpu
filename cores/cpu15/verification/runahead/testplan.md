# Runahead foundation execution plan

The native top is `cpu15_runahead_tb`, with production sources from
`cores/cpu15/rtl/runahead/`. It instantiates all four real RTL components and four
independent public-interface checkers. There are no production fault-injection
ports and no hierarchical DUT-state reads. `+SEED=<positive integer>` seeds the
temporary-byte data generator. The controller and dependency corner products are
deterministic in each seed.

The shared wave-two runner owns authoritative source-bound builds, raw logs,
native coverage, exact RTL mutants and archive revalidation. Ad-hoc local pilots
are diagnostic executions until incorporated into that complete evidence cohort.

## Profiles and native counters

| Profile | EXP_SLOTS | STORE_BYTES | STORE_WORDS | Ordinary bins | Illegal bins |
|---|---:|---:|---:|---:|---:|
| Eight-byte foundation | 2 | 8 | 2 | 606 | 4 |
| Four-byte capacity variation | 4 | 4 | 4 | 126 | 4 |

Both profiles use seeds 1 and 42. The complete test product requires
EXP_SLOTS >= 2 and STORE_WORDS >= 2. Minimal supported production configurations
are checked separately by strict lint; this campaign does not count an aliased
empty/near-full state or evicted half-line as a distinct successful forwarding
case in a one-slot configuration.

Each component has an actual SystemVerilog covergroup. Its bins are sampled only
after the associated public observation has passed its independent checker.
One default illegal bin per component rejects an invalid coverage ID. Completion
requires every expected ordinary bin to be observed. A named
`CPU15_RA_COVER <component>.<index> <name>` line records the first occurrence;
the authoritative native database retains functional SystemVerilog coverage hit
counts using `--coverage-user`. It does not claim code or toggle coverage.

| Component | Ordinary bins | Observation classes |
|---|---:|---|
| Controller | 43 | Trigger notification in five states × direct/backpressured arrival (10); seven reachable warm-reset state/outstanding combinations; five quiescent cold-reset states; five admission gates; sixteen protocol/cancellation corner observations |
| Poison map/datapath | 23 | Depth 1/2/6 × ALU/branch/address × independent-address absent/present (18); all source-owner bits, stale destination, source reallocation, clear, known datapath/branch checks |
| Temporary store | `2 × 2^STORE_BYTES + 8` | Every byte mask with known or poisoned written data; overlap, cross-line access, eviction, all context bits, address overflow, poisoned address, read-before-write, clear |
| Admission credits | 20 | Empty/near-full/full exploration budget × four trigger/demand presence combinations (12); fair critical service, duplicate owner, every stale owner bit, response backpressure, exploration-only/all cancellation, same-edge cancel/response, zero-latency terminal accounting |

Total ordinary bins are `94 + 2 × 2^STORE_BYTES`. The broad full-core interaction
products remain in the original CPU15 verification plan. In particular, these
component observations are not every original byte-mask × overlap × eviction
product on an integrated core, nor an architectural instruction trace.

## Independent models

**Controller:** an ordered queue of accepted exploration owners checks population
and exactly-once matching response removal. A separate shadow snapshot records
the committed image at the accepted request, observes the separately tagged ack,
and compares the restored owner, restart PC and complete image. Live-image changes
after capture cannot affect the expected restore image. The checker rejects
exploration before acknowledgement, restore before drainage, and architectural
permission while the runahead epoch owns state.

The trigger scenarios enter NORMAL, ENTRY, EXPLORE, DRAIN and RESTORE with explicit
handshake backpressure. DRAIN backpressure cases retain a real accepted
exploration obligation to keep the phase reachable. Warm reset covers NORMAL/0,
ENTRY/0, EXPLORE/0, EXPLORE/nonempty, DRAIN/0, DRAIN/nonempty and RESTORE/0. Other
controller-owned exploration populations are unreachable: allocation happens only
in EXPLORE and RESTORE starts only after drainage. Cold reset is tested only under
its transport-quiescence premise. These are not substitutes for the original
full-system reset and outstanding-memory product.

Six additional focused sequences execute actual pseudo-retirement while normal
permissions remain false; hold warm reset through drainage/restore and its
acknowledgement; cancel before checkpoint request acceptance; cancel while
restoration is held; return a late trigger after budget restoration; and return
the trigger or cancel after snapshot capture but before acknowledgement.

**Poison:** each model value carries a set of unavailable ancestors, not a copied
DUT poison bit. Directed graphs of depth one, two and six flow through real
component arithmetic. The final consumer must remain poisoned; branch/address
events must remain absent. A separate known operand chain demonstrates that
independent addresses still issue. Every full-owner bit is changed to check stale
source rejection. Known ADD/address, XOR and equality/inequality results are
checked, including a forced-unavailable result and allocation/execute collision.

**Temporary bytes:** an associative dictionary uses complete context plus byte
address as its key. Resident bytes are removed by independent line/index address
arithmetic on replacement. This checks byte masks, partially overlapping and
unaligned updates, unknown bytes replacing known bytes, context rejection and
read-before-write semantics. A miss is checked as missing information; the test
does not infer legal architectural-memory fallback or claim whole-core store
visibility from the absence of a write port.

**Credits:** an owner/class obligation queue checks total and exploration
population, critical reservations, fair grant selection, stale rejection and
killed-response drainage. The queue contains no DUT slot index. An accepted
request with a same-edge matching response is pushed then removed in the model,
including each critical class. Held responses retain capacity, and cancellation
cannot free it early. Fair progress is conditional on the external memory adapter
and response consumer eventually servicing accepted work.

## Exact source negatives

`mutations.json` specifies four unique, one-expression changes to actual compiled
production RTL. Each mutation uses the unmodified eight-byte test top and must
terminate at the declared independent checker, without a positive completion:

| Mutation | Defect | Required checker identity |
|---|---|---|
| runahead-checkpoint-ack | Start exploration after capture without a matching acknowledgement | `CPU15_RA_CHECKPOINT_GATE` |
| runahead-poison-edge | Drop poison from an independently invalid second operand | `CPU15_RA_POISON` |
| runahead-poisoned-store-byte | Convert an unknown written byte into apparently known temporary data | `CPU15_RA_TEMP_BYTES` |
| runahead-reserved-credit | Permit exploration allocation to choose reserved slots | `CPU15_RA_RESERVATION` |

An unexpected compile failure, timeout, unrelated fatal, duplicate failure or
positive PASS in a negative execution earns no checker-negative credit.

## Result envelope and limits

Start: `CPU15_RA_BEGIN seed=... explore_slots=... store_bytes=... store_words=...`.
Completion: `CPU15_RA_PASS seed=... checks=... cycles=... coverage_hit=... coverage_defined=...`.
`checks` counts executed independent assertions. `cycles` sums the four component
test schedules; the modules execute concurrently in one simulator. It is neither
core cycles nor architectural instruction count. These component tests supply no
speedup, energy estimate, coherence qualification, privilege proof, full reset
proof, or unbounded formal result.
