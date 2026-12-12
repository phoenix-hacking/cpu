# Reuse of the completed CPU13 inherited qualification

The separate exact-candidate CPU13 Actions aggregation was cancelled
after its finite PASS marker. Its Actions outcome is not changed.

This report checks the earlier fully completed CPU13 graduation and
coverage audit from the repository's preserved qualification package.
All 33 packaged digests match, the nine accepted steps and separate
graduation launcher exited zero, and the final log explicitly closes
12 mandatory scenarios. The accepted certificate covers 751 outcomes
(694 positive runs and 57 checker negatives), 17/17 coverage cells and
14 formal safety cases with 84 reached covers.

The named CPU15 candidate matches every bound CPU13 input: 141
graduation source digests, 88 supplemental guard source digests and
19 formal source digests. These inventories overlap. The original
formal archive and its internal certificate match, and the only audit
tool difference is a CPU14-only branch. This supports inheriting the
already qualified CPU13 scope without rerunning hardware tests; it is
not fresh CPU13 Actions success or CPU15 sign-off.

    python3 verify.py /path/to/exact-candidate > receipt.json
