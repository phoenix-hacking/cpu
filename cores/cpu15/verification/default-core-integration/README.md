# CPU15 default-source integration candidate

The candidate uses the production policy module names and a full 64-bit
warm-epoch guard. It keeps the selective repair to its verified context;
otherwise the existing inclusive recovery remains available. The default
names are exercised by the finite fixtures here, but this commit publishes
evidence only. It does not replace the production RTL on main.

Four- and six-wide each passed two reissue and two timer/branch fallback runs,
with 704 reference retirement records in all. The reissue runs preserve
independent work; the fallback runs check precise interrupt entry, return,
and a fresh corrected physical load. A separate old/new guard comparison
checks every observed interface signal across 386 cycles, 24 warm resets
with held owners, 24 stale responses, and six certified tag recycles. The
changed modules also elaborate in the existing CPU15 board's full lint top.
This is not full compatibility coverage or a two-hart Linux userspace pass.

From the repository root:

```sh
bash cores/cpu15/verification/default-core-integration/reproduce.sh /tmp/cpu15-default
bash cores/cpu15/verification/default-core-integration/guard-miter/reproduce.sh /tmp/cpu15-guard-compare
```
