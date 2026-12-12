# Integrated CPU15 poison-branch checker control

The native six-wide release-candidate build changes one real branch
decision: a poisoned branch is forced to take its target. The unchanged
independent RV64 explorer oracle reports the exact pseudo-control
failure before any positive completion, in the first runahead case.
The two preceding non-runahead controls still pass.

The separately archived unmodified native matrix across both widths
and seeds is the positive evidence; it was not rerun. The deliberately
faulty source is a generated simulation-only control, not a production
change.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    PYTHONDONTWRITEBYTECODE=1 python3 verify.py recorded
