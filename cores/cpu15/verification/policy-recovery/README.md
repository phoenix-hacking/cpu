# Policy-core recovery and retained ownership

This additive campaign executes `cpu15_policy_core` itself. It preserves the
older tops and their evidence. It qualifies the finite recovery products below;
it does not promote the original CPU15 stage requirements to complete.

## Actual runahead state and policy reset

`cpu15_policy_recovery_tb.sv` is an explicitly ported version of the original
six-profile recovery fixture. It retains the independent architectural oracle,
4,096-bit checkpoint checks, real coherent provider, full 344-bit owner ledger,
physical tag monotonicity, canceled-response drainage and genuine old-response
injection. The program now retires a machine policy write selecting label 17.
The policy reference model checks that write, and actual warm-reset storage must
clear the label and restore the reset enable mask.

The six profiles request warm reset in ENTRY, the first EXPLORE cycle, EXPLORE
with a held prefetch, held DRAIN, RESTORE, and DRAIN with trigger return while a
prefetch remains outstanding. Each profile restarts the program after the warm
boundary without resetting or editing the coherent provider. It independently
checks 53 architectural records: 14 before reset and 39 after reset.

## Active prediction through repeated warm epochs

`cpu15_policy_active_reset_tb.sv` executes two different RV64 programs: a matching
predicted load and a deliberately changed coherent value. Each program trains
three real loads at one static PC, then performs an architectural store and fence
before a fourth load. That fourth load gets a real value prediction; actual
operand-fabric capture and dependent branch execution remain independently
observed. Branch prediction is explicitly disabled in this active-reset fixture
so the encoded taken dependent branch creates a deterministic real redirect.
The matching profile uses BEQ; the mismatching profile uses BNE, whose wrongly
predicted taken path must be discarded. The monitor binds the branch token to
the load producer observed at allocation. A changed value requires inclusive
replay of the older producer.

Each profile performs **two warm resets without a cold reset**, then completes a
third architectural execution. Warm reset stops new admission and drains already
admitted work. The checker therefore continues checking retirement against the
independent ISA model during drainage. It requires the true predicted load to
return, validation/replay to resolve, and every accepted physical owner to drain
before local reset. It does not assume that a warm request immediately prohibits
all retirement.

Every post-reset prediction must carry a distinct full owner and the current warm
epoch. The fixture also counts exact reuse of the original predicted producer's
local ROB token, generation and physical register. Transport timing can change
wrong-path allocation depth, so that stronger tuple equality is an observed case,
not an assumption for every seeded restart. The two-seed archive must contain at
least four actual exact-tuple reuses under changed epochs; its validator rejects
an otherwise passing campaign that omits them. Every admitted 344-bit transport
owner remains recorded until final drainage, and external physical IDs remain
monotonic across both resets.

The test saves genuine fourth-load response bytes under their original accepted
physical IDs. During the next warm epoch, it injects the old response while the
new predicted load is physically outstanding. In the third epoch it injects both
saved responses, including the response delayed across two warm boundaries.
Each injection must increment the stale count exactly once, produce no adapter
completion or value validation, preserve the exact live prediction and physical
owner, and permit that owner's later real completion. The provider is paused
only while the stale response uses the external response port; no fictitious
internal completion is substituted.

An independent instruction model checks every retirement and authorizes every
coherent store. The wrong-value dependent branch path must never retire.
Committed memory survives reset; actual integer/FP storage, instruction count,
and software policy state clear at the local reset boundary.

## Native execution and evidence

From the repository root after the existing pinned tool bootstrap:

```sh
python3 cores/cpu15/verification/policy-recovery/run.py run --jobs 1
python3 cores/cpu15/verification/policy-recovery/run.py validate
python3 cores/cpu15/verification/policy-recovery/test_validator.py
```

Healthy binaries run with seeds 1 and 42. Provider backpressure and finite
response-delay schedules change with the seed. The declared architectural
profile products and native functional-bin identities remain fixed.

The negative build changes the actual production policy CSR reset expression so
that a previously written label 17 survives local reset. This is a concrete
production-RTL mutation, not a plusarg that asks the checker to fail. It must
stop at the independent `CPU15_ACTIVE_POLICY_RESET` checker and cannot earn
positive or coverage credit.

The receipt binds actual source order and hashes, parameters, pinned runtime
bytes, native generation/link commands and logs, ELF binaries, test commands,
exit status, exact per-profile observations and the native coverage databases.
The independent validator reconstructs that evidence from the archive, requires
all declared ordinary bins and zero illegal hits, and rejects altered or
incomplete artifacts. Generated C++ and object files are disposable build inputs;
the executed binaries and their receipts are retained.

## Recovery combinations and limits

The implemented admission contract makes several apparent Cartesian-product
cases impossible. In `cpu15_policy_core`, `ra_candidate` requires
`!value_prediction_busy`, an eligible issued ROB-head load, no pending interrupt,
and no admission stop. Once runahead becomes active, `ra_barrier` disables value
prediction and ordinary retirement/dispatch. The runahead entry/restore path
flushes the ordinary backend. These gates exclude live architectural value
prediction and conventional backend retirement during the active controller's
ENTRY-through-RESTORE interval. This is a source-level exclusion argument,
supported by exercised runtime assertions; this campaign does not relabel it as
an exhaustive formal proof. A retained physical trigger can outlive restoration,
as the state fixture demonstrates. Its later response is outside that exclusion
argument and does not establish that every delayed-trigger/value-prediction
coincidence is impossible.

A younger branch can resolve while an older prediction is live. The active
fixture observes that recovery and requires it not to acknowledge the older
value replay. When actual value failure later reaches the replay handshake, the
redirect must be inclusive at the older producer token and original load PC.
This is a real reachable branch/value/reset ordering test. It is not a claim
that all three request offers occur on exactly the same edge.

The supported execution product here is six-wide, 16 ROB entries, 48 integer and
48 FP physical registers, two exploration slots, a 128-cycle runahead threshold,
64 pseudo-operation budget, and the default 16-entry/threshold-two value table.
Full interrupt/trap pairwise coincidence coverage, all alternate core/configuration
products, minimum-width exhaustion and provider-certified tag recycling,
unbounded fairness, complete stage UVM, performance benefit and physical signoff
remain separate obligations. CPU15-V008/V009/V011 and CPU15-G001 must retain
those limits in any aggregate completion report.
