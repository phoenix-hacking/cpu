# CPU15 policy-core ordinary trigger-return matrix

The earlier [trigger-return matrix](../trigger-completion/README.md) tested
the preserved runahead-only core. This campaign tests the actual
`cpu15_policy_core` at widths four and six. It leaves the earlier archived
artifacts and production RTL unchanged.

The generator pins the previous oracle by hash, substitutes the current
policy core, wires coherent idle to outstanding provider traffic, and
derives the expected policy domain from the independent ISA model and
the reset label. This program does not write the policy label. The replay,
coherent-store, architectural checkpoint, retirement, physical-owner, and
temporary-byte checks retain their original semantics.

Each seed runs 16 cases: eight earlier scenarios on this distinct core,
plus a real physical trigger return in each of ENTRY, EXPLORE, DRAIN and
RESTORE with short or delayed provider holds. The accepted provider
response must precede the controller notification by one cycle; on
RESTORE the later notification must be suppressed. ENTRY is required not
to start exploring. Other new scenarios require independent exploratory
operations and two real outstanding prefetches.

Run from the repository root with Verilator 5.054, a native C++ compiler,
GNU make and Python 3:

```sh
bash cores/cpu15/verification/policy-trigger/run.sh /path/to/output
python3 cores/cpu15/verification/policy-trigger/validate.py /path/to/output
```

The validator reads each executable exit code, all case and timing records,
and the native 62 ordinary and four illegal covergroup bins separately.
A baseline oracle incorrectly insisting on domain zero was rejected at
the entry-owner checker on the new core. That is an oracle compatibility
control, not an intentionally corrupted production build.

## Accepted result

All four runs passed: **64 cases, 3,904 architectural retirements, 3,660
exact trace comparisons and 704 independently authorized coherent stores**.
Each run hit all 62 ordinary native bins and no illegal bins. The [receipt](receipt.json)
binds the build sources, simulator executables, logs and native data.
Revalidate the retained logs and coverage without rerunning a simulator:

```sh
m=cores/cpu15/verification/policy-trigger
python3 "$m/validate.py" "$m/recorded"
python3 "$m/test_validate.py" "$m/recorded"
```

The matrix addresses the ordinary-return part of CPU15-V004. It does not
close the remaining combinations with interrupt, warm-reset, identity and
recovery conditions, does not qualify Linux boot, and does not graduate CPU15.
