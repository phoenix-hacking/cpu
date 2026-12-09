# CPU15 wave-one value predictor contract

`cpu15_value_predictor` is a standalone, direct-mapped last-value table. It is
the prediction and confidence foundation for CPU15; it does not put speculative
values into the CPU14 backend, authorize retirement, implement a privileged CSR,
or implement runahead. Full-core integration and the original CPU15 graduation
requirements remain separate obligations.

## State and parameters

Each entry retains a valid bit, the complete PC, the complete trust-domain tag,
one `XLEN`-bit value and a saturating confidence counter. The defaults are sixteen
entries, a two-bit counter, eligibility threshold two, a 64-bit PC/value and a
16-bit domain tag. `ENTRIES` must be a positive power of two. Counter width is
1–16 bits; threshold is 1 through the largest counter value. Data and tag widths
must be positive. These are elaboration contracts; the executed campaign defines
which parameter combinations have qualification evidence.

For placement, let `I = max(1, ceil(log2(ENTRIES)))`. Start an `I`-bit index at
zero. XOR PC bit `b` into index bit `b mod I`, then XOR domain bit `b` into index
bit `b mod I`. A one-entry table always selects index zero. The hash does not
qualify a prediction: both complete stored tags must match the lookup. Distinct
PCs or domains with the same placement index are aliases and cannot hit one
another's entry.

## Lookup and update timing

The table has one combinational lookup port and one training port. Before a
rising edge, lookup observes the old stored state. There is no same-edge training
bypass. After the edge, it observes the accepted update.

Reset asserted, prediction disabled, lookup invalid, global flush, matching
domain flush or tag miss makes **all lookup outputs zero**. On a permitted tag
hit, `lookup_hit_o` is one and `confidence_o` exposes the stored confidence. The
predicted-valid signal is one only when confidence meets the threshold;
`predict_value_o` is zero otherwise. Consequently a low-confidence hit is visible
as a table hit but supplies no guessed value.

`train_accepted_o` is a combinational accepted-edge indication, not a registered
completion pulse. The following conditions must all hold at the sampling edge:

- Reset is released and the predictor is enabled.
- The training event is valid and belongs to a committed instruction.
- Its real value and memory-order validation are valid.
- It was not squashed.
- Neither global flush nor a flush of its domain is asserted.

Every accepted rising edge represents one distinct committed observation. The
port has no outstanding-request queue or transaction deduplicator: its caller
must drive retirement acceptance events, rather than hold a completed
instruction's training-valid signal for multiple edges.

The caller must produce these facts from actual architectural retirement and
legal value/order validation. A guessed value, execution completion alone, or
mere equality between guess and response does not supply this contract. The
wave-one validation tracker supplies a separate prerequisite for this future
integration; this table does not infer instruction age or memory legality.

An accepted observation updates the selected entry as follows:

| Old entry and observation | New value and confidence |
| --- | --- |
| Invalid entry or different complete PC/domain tag | Install the actual value and new tags; confidence zero. |
| Same tags, different actual value | Replace the value; confidence zero. |
| Same tags, identical actual value | Retain the value; increase confidence by one, saturating at its maximum. |

With default threshold two, a new value therefore needs its installation plus
two identical subsequent committed observations before it becomes eligible. A
value change from 7 to 9 immediately removes eligibility and starts training the
actual value 9. Rejected training leaves the table unchanged except for an
independent reset or flush operation.

## Reset, flush and disable policy

Reset is synchronous and active low. It must span a rising edge to clear retained
state. Lookup and training qualification are suppressed immediately while
`rst_n` is low. Reset and global flush clear every entry, including its tags,
value and confidence. A domain flush clears every valid matching-domain entry.
Flushing does not depend on prediction being enabled.

A matching-domain flush suppresses lookup and training for that domain on the
same edge. Other-domain lookup and training may proceed. If other-domain
training targets an entry cleared by that domain flush, the new observation
installs at that slot; the flushed domain cannot be resurrected by same-edge
training. Global flush suppresses all training and lookup.

Disabling suppresses all lookup outputs and all training but retains existing
entries. Re-enabling can use those retained entries only through exact PC/domain
tag checks. A platform that requires erasure at a trust-boundary transition must
assert the appropriate flush. This interface policy does not claim whole-core
timing noninterference or define the privileged control's architectural boundary.

## Verification boundary

The independent testbench models its own table and committed-observation
history. It must check confidence reset, increment, threshold, saturation,
mismatch, replacement, aliasing, enable/disable, full-domain comparison and
simultaneous flush/training cases through public outputs. A scoreboard must not
read DUT table arrays to calculate its expected result.

The RTL contains one exact `!train_squashed_i &&` guard in the acceptance
expression. The negative campaign removes that guard in an isolated copied
source, then supplies a squashed training event and requires the independent
confidence/update checker to reject it. The ordinary DUT remains unchanged.
Accepted negative executions are evidence that the checker detects the
deliberately invalid behavior; they provide no positive prediction coverage.

This module contributes to CPU15-V002 and CPU15-V010. The core-level training
ancestry, privileged control timing, epoch rollover, precise recovery, original
inherited workloads and all other CPU15 requirements must be established by
their own integration evidence before stage graduation.
