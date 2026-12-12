# Four-wide CPU15 predictor confidence matrix

The exact release candidate is elaborated at width four for all nine
declared entry-count and threshold pairs (1/4/16 entries and 1/2/3
threshold). Two seeds per pair use the existing independent saturating
history and ISA checks. The separate 16-entry/threshold-2 build makes the
actual RTL confidence counter wrap instead of saturating; it must be
rejected by the specific confidence checker.

This complements the separate accepted six-wide evidence. No archived
same-input test was rerun. This is a finite geometry matrix, not every
legal parameter combination and not a closure of reset or squash
composition.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    PYTHONDONTWRITEBYTECODE=1 python3 verify.py /path/to/exact-candidate .
