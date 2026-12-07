# Joint cursor domain and accepted backing ownership

This document explains the finite domains checked by
`cpu12_frontend_owner_matrix_tb.sv`. Runtime qualification comes from canonical
source-bound runs and `stage-qualification.py`; this derivation by itself is not
execution evidence. The cursor tuple is sampled once, before the clock edge,
with pattern bits `(R<D, D<F, F<P)`.

The V001 domain contains **396 joint cells**, each required independently in both
`owner-cursors-seed-1` and `owner-cursors-seed-42`. It is the complete product of
occupancy, the simultaneous three-bit relation pattern, observed physical wrap,
and actual pressure source, after the explicitly enumerated causal exclusions.
Separate pairwise marginals cannot satisfy this domain.

| Live occupancy | Legal joint pattern / wrap combinations | Cells including four pressures |
|---:|---|---:|
| 0 | `000`, either wrap; physical fetch/provider pressure only | 4 |
| 1 | `001`, `010`, `100`, either wrap | 24 |
| 2 | Every nonempty pattern except `111`, either wrap | 48 |
| 3–5 | All seven nonempty patterns, either wrap | 168 |
| 6–7 | All seven nonempty patterns; `010` requires wrap | 104 |
| 8 | All nonempty patterns except `010`, either wrap | 48 |

Each pressure predicate names work actually withheld at that same boundary:
a held fetch offer with ready low, an accepted mature physical response withheld
by the provider, an offered dispatch instruction with ready low, or the oldest
uncommitted backend owner being ready while retirement is held. Several pressure
sources may coexist. Zero-occupancy transport cases retain an actual physical
obligation after its logical FTQ consumers have been cancelled.

Expected state comes from accepted public event history and independent raw
instruction bytes. The FTQ/reference ledger also checks each physical RTL slot
passively. Each candidate scan advances on an actual probe only after successful
demand-page authority and available reserved capacity. The expected physical
count comes from the independent accepted-transport ledger, adjusted for that
edge's accepted request and response; the probe mask must match it. Successful
refills are matched to the selected response's token, epoch, address, value and
prefetch bit. Thus resident, coalesced and outside-page scan completion is handled
without assuming that two accepted prefetch requests imply completion.

All constructors use actual reset, requests, returned bytes, decode, dispatch,
backend references and retirement. Only legal predictor-table contents are
prepared. They never deposit FTQ entries, scan cursors, cached bytes, transport
owners, instruction FIFO entries or backend references. The seven normal patterns
use retained delivered owners, partly consumed regions and completed/uncompleted
scan prefixes. Additional cases explicitly create and check the cancellation
transients described below.

## Structural cases

`R` is the oldest live FTQ identity, `D` the oldest undelivered identity, `F`
the oldest undelivered identity with fewer than two scanned candidates, and
`P` the next allocation identity. Every empty cursor uses `P`. Thus
`R <= D <= F <= P`. A nonempty queue needs at least one strict relation, and
the minimum live occupancy is the number of strict relations. Pattern `000`
therefore requires zero occupancy. Physical held-fetch or accepted-provider
obligations can survive that empty-FTQ state; dispatch and retirement cannot.

Successive physical allocations must count `new_slot <= previous_slot` as a
wrap. Equal-slot reuse searches around the whole ring because the search
starts at `previous_slot + 1`. With this observation rule, wrap zero implies
at most eight actual allocations since cold reset.

## Pattern 010 with many live entries

Pattern `010` means `R=D<F=P`: every undelivered live region has completed its
two candidate scans. With no canceled younger regions, degree at most four
allows only the oldest region and at most four younger identities to complete
those scans, so occupancy is at most five. The integer identity-distance gate
does not become more permissive when there are identity holes.

Cancellation does create additional legal states. The supplied constructor
first retains four delivered JAL owners while four younger undelivered
regions complete their scans. Four actual retirements release the older
owners one physical slot at a time. A fifth undelivered region is allocated
and scanned, followed by three younger regions. Its accepted latency-four
backing correction cancels those three. The same edge frees one, giving
occupancy seven; a sleeping reclaim edge gives six. The oldest partially
decoded region has real queued or backend references, so all four pressure
sources are feasible. These states have actual physical wrap.

Occupancy eight is impossible for pattern `010`. While `R=D`, decode has not
passed the oldest undelivered region, so any younger region made delivered by
cancellation has no references. The correction frees one such region on the
same edge and suppresses allocation, leaving at most seven. A subsequent new
allocation starts with scan cursor zero and can advance at most once on that
edge, so it restores `F<P`. Without new allocation, occupancy cannot increase.

## Why cold, unwrapped occupancy six or seven is excluded at latency four

The relevant conditions are the implemented cold-reset state, the actual
four-stage backing pipeline used by the cursor tier, and the fixed two scans
per region. They are not exclusions inferred from a driver timeout.

Let `A` be the total number of accepted FTQ allocations and `C` the total
number of physical frees before the sampled state. Wrap zero implies `A<=8`,
and occupancy is `A-C`. Pattern `010` with occupancy above five requires a
younger cancellation. Its creating correction immediately contributes a
physical free. Thus occupancy seven permits no earlier free; occupancy six
permits at most one earlier free.

Consider the last active backing correction that creates the required
cancelled tail, and let its original allocation identity be `i`. At most
three younger allocations can precede its latency-four return edge, because
the correcting edge itself suppresses allocation. To leave seven live
entries, `i>=5`; to leave six, `i>=4` when `A=7`, or `i>=5` when `A=8` with
one earlier free. With `R=D`, the retained prefix through `i` contains at
least `i` undelivered regions if there was no earlier free, or `i-1` if there
was one. A previous cancellation cannot provide a second hidden delivered
prefix in this budget: its reference-free tail is reclaimed each cycle, and
an already accepted younger lookup from that tail returns stale rather than
creating another active correction. Decode cannot create a younger delivered
region while the oldest region remains undelivered.

Before allocation `i`, any cycle that can advance a prefetch scan also
allocates a region while a slot is free. Sleep, recovery, context blocking,
interrupt drain and repair do not create extra scanning-only opportunities.
There cannot have been an earlier full-queue scanning interval: `i<=7` for a
correction with a younger victim, and a full queue requires eight live prior
allocations. After acceptance of `i`, at most three further scan edges occur
before its backing return. This gives at most `i+3` candidate-scan edges.

The first two allocation edges cannot advance a prefetch cursor after cold
reset. The first region must be allocated before its demand can be created;
creating that first demand also permits the second FTQ allocation. Page
authority requires the subsequently accepted demand response. Even allowing
the transport to finish while the frontend sleeps, at least those first two
scan opportunities are absent. Consequently at most `i+1` scans have completed
before the correction. The retained prefix needs at least `2*i` scans with
no earlier free, or `2*(i-1)` with one earlier free. For the identities above,
both lower bounds exceed `i+1` (the smallest one-free case is `i=5`, requiring
eight scans when at most six were available).

Waiting after the correction cannot rescue an unwrapped missing scan at
occupancy six/seven. A sleep/flush/blocking edge cannot scan. An awake edge
with a free slot allocates a new unscanned region; that immediately makes
`F<P`, and once all eight first-pass slots have been used it also records
wrap. A further cancellation/free either obeys the same identity/scan budget
or reduces occupancy below the two exceptional values.

This argument is deliberately specific to the latency-four cursor fixture.
It must not be advertised as an exclusion for an arbitrary backing latency,
arbitrary initial page authority, or manually deposited FTQ/cursor state.


## V003: accepted lookup ownership at every actual backing latency

Eight separately compiled owner tiers instantiate actual `BACKING_LATENCY` values
1 through 8. Each accepts real fast lookups, records their dynamic token, epoch,
PC and due cycle, and checks the actual slow return exactly that many cycles later.
At that return boundary, the independent physical-slot ledger counts live younger
identities and determines whether the original slot now belongs to a later owner.
A reused-slot witness requires the replacement identity to be real and newer.

The domain contains **203 cells**, each required in both seed 1 and seed 42 runs.
Classes are agreement, beneficial override, harmful override, recovery-stale and
consumed-stale. The first four classes contribute 157 cells; explicit
consumption/retirement races contribute 46. Per-latency totals are 3, 9, 15, 21, 27, 33, 44
and 51. The normal run-marker minima are lower bounds; the qualification validator
requires exact equality with every declared legal cell in each run.

Accepted beneficial and harmful overrides are followed through actual execution
and retirement. The independent raw-byte/PC oracle checks the eventual branch
target, and the corresponding useful/harmful counter must advance. Recovery-stale
cases require an earlier actual recovery, while consumed-stale cases keep the
same epoch and require a real decode reference before the return. Their reuse
variants retire that exact owner normally and verify that its replacement later
keeps its own instruction and predicted target despite the old stale return.

For a latencyL lookup, at most L-1 younger allocations can precede its return.
Recovery-stale uses one earlier recovery edge, reducing that limit to L-2;
physical reuse additionally requires a new younger owner. Consumed-stale first
becomes possible at latency 2 because the warm-cache target decodes at accept+1.
Its reused-slot construction needs the real issue/result/commit/retirement chain:
the target retires at accept+6, making latency 7 the first checked reuse boundary.
These causal distinctions are recorded per excluded tuple in the domain file.
They are not substituted with a common stale-case bound.

The canonical commands are the declared `frontend-owner-l1` through
`frontend-owner-l8` tiers and their positive runs in `sources.json`. The consumed
helper is an explicit tier asset and is compiled through the owner testbench's
include. No original canonical frontend campaign or negative test is removed.
These are finite RTL interaction tests, not a proof of arbitrary initial state,
arbitrary population, every latency, or all possible processor executions.
