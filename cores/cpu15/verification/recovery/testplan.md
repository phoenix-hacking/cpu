# CPU15 integrated recovery and reset profiles

## Finite contract

This additive campaign runs the existing six-wide `cpu15_runahead_core` with a
16-entry ROB, 48 integer and 48 floating-point physical registers, the default
two exploration data slots, a 128-cycle runahead threshold and a 64-pseudo-op
budget. Value prediction is disabled to isolate architectural runahead recovery.
The production RTL and earlier qualification inputs remain unchanged.

Each invocation runs six independent cases. A cold reset establishes each case;
within the case the complete core performs a real warm reset, preserves its
coherent memory, and executes the program again. The coherent provider is neither
reset nor rewritten across a warm boundary. Its accepted transactions, genuine
response bytes, physical IDs and obligations continue through the reset.

The campaign seeds perturb provider backpressure, coherent service delay and
response release order. Cases use `seed + profile` for their provider seed.
Neither seed changes the instructions or expected architectural result.

## Profiles and observed stimulus

| Profile | Reset assertion state | Outstanding transactions at assertion | Trigger ordering |
|---|---|---|---|
| 0 | ENTRY before checkpoint capture/acknowledgement | Original trigger; no exploratory request | Returns at least eight cycles after actual restore |
| 1 | First EXPLORE cycle after acknowledgement, before any exploratory admission | Original trigger; no exploratory request | Returns after actual restore |
| 2 | EXPLORE after a real temporary store and known-address prefetch | Original trigger and buffered prefetch, plus any accepted instruction response | Prefetch held for 12 reset cycles; trigger returns after restore |
| 3 | DRAIN reached by disabling runahead with the real prefetch held | Original trigger and held prefetch | Prefetch held for 12 reset cycles; trigger returns after restore |
| 4 | RESTORE reached after disable and complete exploration drainage | Original trigger only | Warm reset on actual RESTORE edge; trigger returns after restore |
| 5 | DRAIN reached by disabling runahead with the prefetch held | Original trigger and held prefetch | Trigger released three cycles after reset; physical return and controller acknowledgement occur in DRAIN while prefetch is held for 20 cycles |

The test drives top-level policy/reset inputs and the external response
transport. It never forces a DUT state or substitutes an internal completion.
The monitor verifies the observed controller state again at the first rising
edge on which warm reset is present. Profiles 0 and 1 explicitly reject any
prior exploratory admission or pseudo execution.

ENTRY reset must still capture and initialize the checkpoint and receive its
matching acknowledgement before leaving ENTRY. Reset first requested in
RESTORE does not rewrite the controller's recorded cancel reason: production
freezes that reason in RESTORE. Profile 4 therefore expects the previous cancel
reason while requiring complete warm reset, drainage and state clearing. Other
profiles require reset priority in the saved reason.

Physical trigger return precedes its registered controller notification.
Profile 5 requires both events in DRAIN while a real prefetch remains buffered.
A return after restore cannot satisfy this obligation.

## Independent correctness observations

The pre-reset program retires 12 records, establishing nonzero integer state,
FP state (`f1 = 85`), machine FP enable state and an architectural memory store
before its trigger load. At capture the monitor compares all integer and FP
registers against an independent ISA model, saves all 4,096 checkpoint bits and
records the architectural instruction counter.

While the epoch is live, every monitored cycle checks the committed image,
instruction counter, retirement prohibition and coherent memory. Temporary
exploration stores must remain invisible. Accepted pseudo events are checked
against the unchanged independent fetched-instruction/dependency/temporary-byte
model. Actual fetched bytes must match the separately built program image.

Every adapter admission creates an independent 344-bit owner record. Physical
send must preserve its request. Response must retain the same physical ID, class
and genuine bytes, discharging that owner exactly once. All exploratory owners
must return before restore; all owners, including the original trigger, must
return before local reset. External tags remain monotonic across warm reset;
fresh owners must carry the incremented epoch.

Canceled prefetches must return genuine coherent data (`11`) without reaching
the cache-fill interface. In profile 4, this happens during ordinary cancellation
before warm reset; in other late profiles it happens under warm reset.

At restore, the monitor checks the interface image and actual post-edge physical
committed image. The latter `CPU15_RECOVERY_RESTORE` assertion detects the
production backend mutation corrupting restored `x20`. An uncorrupted interface
bus alone cannot satisfy it.

Local reset must follow complete owner/provider drainage. It must clear actual
integer storage, FP storage/status and `minstret`. The committed store must
survive while temporary stores remain invisible. Only the independent ISA model
then restarts; the provider is preserved. The actual core retires 37 further
records, including FP execution and three further stores. Independent model,
coherent memory and retirement stream must agree. Final quiescence must drain
every accepted physical owner.

## Delayed pre-reset duplicates

Each case saves the original trigger response only when it genuinely returns
under its accepted physical ID. After warm reset, the test waits for a fresh
physical owner to be outstanding while the normal provider is not presenting a
response. It replays the saved response externally and pauses ordinary response
consumption during that replay.

The replay selects a specific independently recorded fresh owner: epoch one,
physically sent, not returned, and using a different physical ID from the old
response. Both that exact owner and a real provider obligation must be live at
replay acceptance. The old response must be consumed without an adapter
completion, increment the stale counter exactly once, and leave the selected
owner live across that edge. That same owner must eventually return. Fresh requests must
still complete through the ordinary provider and independent owner ledger. The
architectural restart and final drain checks remain active. The saved response
is held unchanged until accepted; invented bytes earn no duplicate credit.

## Predeclared acceptance and limitations

Each seed must observe six resets/checkpoints/restores, 294 independently checked
architectural records (72 before reset, 222 after), 24 physical/coherent stores,
18 FP records, four canceled prefetches, six stale duplicates and one trigger
return/notification pair in held DRAIN. All 34 ordinary native functional-bin
identities must be hit; the single illegal identity must remain zero.

Original CPU15 requirements remain open. These profiles do not cover every
state/outstanding-count/delay product, all reset/interrupt coincidences,
prediction/runahead overlap, tag exhaustion/recycle, all privilege/domain
transitions, provider fairness or unbounded progress. Production excludes active
value prediction from runahead entry. This campaign does not establish whole-core
formal proof, complete UVM stage closure, performance benefit or physical closure.
