# Exact CPU15 release-candidate trigger-state sweep

The earlier policy-trigger results were preserved for their original
production source bytes. The current release candidate changes that core,
backend and prediction controller. This reruns no valid same-input test:
it qualifies the original independent shadow/ISA oracle against the
exact new production-named CPU15 candidate.

At each of widths four and six and seeds 1 and 42, the oracle checks
ordinary physical trigger response in ENTRY, EXPLORE, DRAIN and RESTORE
under both short and delayed finite provider holds. It checks exact
controller notification or explicit suppression at the restore boundary,
checkpoint equality and architectural register restoration, no
pseudo-retirement on the architectural interface or increment to minstret,
and physical owner drainage. The additional eight legacy cases run per
profile; complete native coverage identities are checked, not counted
from log declarations alone.

This qualifies the directed V004 timing matrix only, not every timer,
warm reset, recovery or external-service composition, or stage sign-off.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    PYTHONDONTWRITEBYTECODE=1 python3 verify.py /path/to/exact-candidate .
