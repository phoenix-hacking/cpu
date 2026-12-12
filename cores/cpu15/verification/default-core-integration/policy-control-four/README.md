# Four-wide native privilege and speculation policy on CPU15

This tests the exact CPU15 release candidate at the previously lint-only
four-wide geometry, keeping the original independent architectural,
coherent-store and predictor-history oracles and declared native bins.
The existing six-wide execution evidence is kept and not rerun.

- Ten privileged control cases: real CSR forms and retirement backpressure,
  colliding labels at the same load PC, software enable transitions,
  external hard cap, user/supervisor access denials, MPRV privilege and
  the maximum legal label.
- Three actual runahead cases: software disabled, software enabled, and
  an external cap. The checks include checkpoint domain ownership,
  read-only exploration, restoration and fresh retry, and exact trace
  agreement between enabled and hard-capped execution.

The original outcome parser checks every per-case contract; only the
declared WIDTH is changed. Native counter identities and positive/illegal
counts are independently compared to the unchanged inventory. This is
not new four-wide negative-mutation coverage and does not exhaust policy
lifetime, all traffic, or CPU15 architecture sign-off.

Use exact candidate 6468285166334f80b05d4eead917baf05ac46f52, Verilator 5.054
and GCC 14.2. Do not use a combined RTL glob; the explicit source lists
bind the intended policy core.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    PYTHONDONTWRITEBYTECODE=1 python3 verify.py /path/to/exact-candidate .
