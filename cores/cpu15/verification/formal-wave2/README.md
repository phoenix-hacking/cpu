# CPU15 wave-two reduced runahead formal campaign

This campaign elaborates the actual standalone runahead controller and admission
credit ledger. It is component evidence toward V004, V007 and V011. It does not
instantiate the CPU, prove an architectural checkpoint adapter, qualify poison
or temporary-store integration, prove the real memory system fair, or graduate
CPU15. The native runahead campaign remains separate evidence.

## Cases and finite boundary

| Case | Reduced instance | Required executed result |
|---|---|---|
| Controller | Three-bit complete owner; four-bit restart PC; eight-bit committed image; two exploration slots | Thirteen public-interface/history assertions through fourteen modeled states; eight concrete reached covers |
| Credit safety | Two-bit complete owner; two exploration slots plus dedicated trigger and demand reservations | Six assertions through twelve states; eight reached covers |
| Credit progress | Three-bit owners in the same actual ledger; two initial exploratory requests, then a persistent demand and optional competing trigger | Three assertions through twelve states; three reached covers, under the explicit bounded response assumptions below |
| Checkpoint-ack negative | Same controller and unchanged harness, with only the transition guard additionally admitting the captured-request flag without acknowledgement in an isolated RTL copy | Exactly `formal_checkpoint_gate` fails with a concrete captured-but-unacknowledged checkpoint witness within eight states |

The clocked experiment starts with a transport-quiescent cold reset at state
zero. Subsequent states keep that cold reset released. The controller's warm
reset, cancel, budget stop, checkpoint backpressure, restoration backpressure,
trigger notifications and exploration response inputs remain symbolic. Thus
the controller safety case makes no eventual-memory-response assumption: it
may remain correctly draining forever beyond this finite bound. It does not
prove reset at an arbitrary point in an external transport transaction.

Controller owner labels are fresh values 1–7 for each notification stream;
entry/exploration admission stops at exhaustion. Labels never wrap or restart
after cancellation. The credit safety harness allows any of the four full
owner values, including a duplicate live offer, but assumes a terminated label
is never offered again. Responses remain arbitrary, including stale values and
values differing only in the most significant owner bit. This expresses the
components' complete-identity nonreuse contract; it is not a proof of a real
tuple allocator, arbitrary epoch rollover or cross-domain noninterference.

## Independent observations

The controller harness stores only accepted public entry/checkpoint events, the
captured complete image and an abstract owner membership bitmap. It does not
read the DUT's internal state or ledger slots and does not duplicate its state
transition equations. The exposed phase output is checked against accepted
checkpoint history. Exploration, drainage and restoration require a genuinely
acknowledged captured checkpoint; normal retirement/store permission remains
blocked while the independent epoch history owns the context. Restoration
requires an empty accepted-obligation map and exactly the original owner, PC
and image. Checkpoint and restore offers are stable while backpressured.

Additional assertions check entry eligibility, full-owner acknowledgement and
trigger qualification, exact accepted/stale response accounting, same-edge stop
gates, and warm-reset completion. Covers require actual pseudo-retirement,
restoration despite a changed live image, canceled drainage with an obligation
held, completed warm reset, same-edge capture/acknowledgement, a wrong-owner ack,
a stale response with other work live, and a held restore payload.

The credit safety model uses a bitmap and category per abstract owner. It
contains no DUT slot index. It checks class population, dedicated free capacity,
one accepted admission, critical priority, exact full-owner terminal matching,
killed-response state, and cancellation without premature release. A continuously
eligible critical class that loses one arbitration opportunity must win the
next; the class cannot become eligible merely by terminating its existing
occupied slot on the same edge. Covers require full exploration occupancy with
both reservations free, each critical grant at full pressure, killed drainage,
backpressured cancellation, high-owner-bit stale rejection, zero-latency critical
completion, and the subsequent fair demand turn.

### Explicit bounded progress assumptions

The progress case first offers two exploration owners at modeled cycles one and
two. It assumes no responses during those setup cycles, so full exploration
pressure is reachable. At cycle three it offers a fixed fresh demand until
accepted, alongside an optional fresh trigger and an optional further exploration
owner. Each owner is offered at most once after acceptance; neither cancellation
nor disabling exploration is applied in this focused service experiment.

For **every** accepted request, a public pending-owner history counts elapsed
edges. By its fourth subsequent edge the environment must present that exact
owner with both response-valid and response-consumer-allow asserted. This is an
explicit bounded fairness assumption on the real adapter and consumer, not a
result proved about memory. Stale responses and shorter delays remain allowed.
All assumptions are in the retained harness and emitted SMT model.

Under those assumptions the persistent demand must be accepted by the end of
cycle four, and its matching response consumed by the end of cycle eight. The
clocked assertions observe those facts at cycles five and nine respectively.
The safety/cover commands use satisfiability prechecks at every checked state;
the covers additionally produce concrete traces for a competing trigger while
full, the demand admitted while full, and delayed demand completion after full
pressure. This is a finite conditional service result, not unbounded liveness.

## Reproduction and retained evidence

The unchanged CPU14 bootstrap installs the pinned Yosys/SMTBMC/Z3 toolchain.
`toolchain.json` binds the exact installed executable/model-generator/solver
files to the previously qualified tool cohort. The source-bound `tool.py` entry
point avoids platform-specific interpreter shebangs in installer-generated
launchers. No native compiler is used here.

```sh
sh cores/cpu14/verification/formal/bootstrap.sh
python3 cores/cpu15/verification/formal-wave2/run.py run
python3 cores/cpu15/verification/formal-wave2/run.py validate
```

Actual production sources are passed to `read_slang`, memory mapping,
asynchronous-reset conversion and SMT emission. Safety and cover are distinct
SMTBMC/Z3 invocations; the actual source mutant is a third role and never earns
safety credit. Each command retains its arguments, source/tool hashes, exit
result, raw log, emitted finite bit-vector model, raw SMT queries and concrete
VCD witnesses. A timeout, unknown result, incomplete bound, unreached cover,
unexpected assertion or stale source cohort fails the gate.

The only generated deliverables are `evidence.json` and `evidence-run.zip`.
Archive-only validation does not consult local build receipts or require installed
solvers. It checks an exact member inventory, source snapshots, command recipes,
all safety steps, named properties and covers, decoded VCD goal histories, and
the specific negative checkpoint failure. The JSON and ZIP may be relocated:

```sh
python3 cores/cpu15/verification/formal-wave2/run.py validate \
  --certificate /path/to/evidence.json --archive /path/to/evidence-run.zip \
  --source-root /path/to/checkout
```

Importing the runner executes no CLI. Its public function is
`validate(certificate_path=None, archive_path=None, source_root=None)`. The exact
input inventory is its `SOURCES` tuple: the two production modules; runahead
contract/testplan; the three formal harnesses, cases, runner, entry point, archive
regression tests, README and toolchain
pin; and the unchanged CPU14 formal requirements, bootstrap and arithmetic
solver control. Neither native wave-two inputs nor generated native/formal
evidence are dependencies, avoiding circular source binding. Only a validated
generated certificate plus raw archive records executed proof credit.

After producing the actual evidence pair, `python3
cores/cpu15/verification/formal-wave2/test_archive.py` checks relocated validation
and rejects adversarial case, command, bound, source, tool, assertion, witness,
mutation and archive-inventory changes. Those transport tests recompute ZIP and
receipt hashes, so semantic rejection is tested beyond a broken outer checksum.
They are validator tests and receive no RTL proof credit.
