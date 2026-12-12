# CPU15 directed reset × physical-ownership matrix

The exact CPU15 release candidate passed a directed warm-reset and
eligible machine-timer case at each active runahead state, with and
without an accepted physical owner at reset. In all eight cells,
four- and six-wide models and seeds 1 and 42 check the same manual
architectural obligations: checkpoint restoration, committed memory,
stale-response rejection and one precise timer/MRET after rearm.

| State | Owner retained | No owner remains |
|---|---|---|
| ENTRY | Original root was held | Original root drained within ENTRY |
| EXPLORE | Original root was held | Root drained on the preceding accepted checkpoint acknowledgement |
| DRAIN | Original root and exploratory traffic were held | Registered trigger ended EXPLORE after root drainage |
| RESTORE | Original root persists across restore | Every accepted physical owner has drained |

The audit rechecks exact source hashes, source-bound campaign drivers,
raw-derived recorded data, native target states and all 32 result
cells without rerunning existing tests. It accounts for 2,144 confirmed
retirements in these cases. Cases with no physical owner still inject a
genuine duplicate of an earlier response after a new owner is live.

This finite matrix is accepted at the named configuration. It does not
claim every reset, branch, prediction-validation or traffic ordering.
No blanket architecture sign-off is implied.

    python3 check.py /path/to/exact-candidate /path/to/evidence/default-core-integration
