# CPU15 retained physical trigger and fresh architectural prediction

This finite recovery case trains a static load through three architectural
retirements. The fourth root reads a genuinely different value through
the ordinary provider, which holds that original physical response for
900 cycles. Runahead starts with value prediction disabled for this
root, explores, then restores before the original response arrives.
The test re-enables the trained predictor at restore.

On the tested policy core the registered ordinary path still owns the
original physical return. For every observed cycle from restore until
that return, the architectural head remains empty and there is no new
value prediction. Once the old response drains, a distinct architectural
owner predicts the trained value 7, validates against actual 9, and
replays exactly once. The original architectural token is sampled from
accepted runahead entry; its separate provider ticket is recorded but
is not used in place of that token. The final program and packed ISA
trace match a prediction/runahead-disabled run.

This is a reachable bounded serialization and recovery witness. It does
not prove all possible original-trigger and later-redirect schedules
or a universal non-overlap theorem.

Use exact candidate 6468285166334f80b05d4eead917baf05ac46f52 with Verilator
5.054 and GCC 14.2. The sibling generator only supplies source text.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    python3 verify.py .
