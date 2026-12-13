# CPU9 backlog: conditional map clearing and checker controls

This campaign closes **CPU09-V003** and **CPU09-G003**. It does not close the
broader producer-lifetime, arbitrary-delay formal, or stage-graduation gates.

## Conditional-map interaction matrix

The new backend test enumerates **381 cells**. Every integer and FP architectural
name is tested, including distinct treatment of immutable x0 and writable f0.
For each writable name, the retiring writer either remains the latest map owner
or has a younger same-name writer. Retirement is crossed with three cases:
no dispatch on that edge, a dependent consumer on that edge, and a two-lane
writer/consumer bundle on that edge. Each consumer uses all three source slots.

There are 63 writable names × 2 map relationships × 3 rename cases = 378 cells,
plus the three x0 controls. The `map already points to a younger writer` case
cannot exist for x0 because integer-zero writes create no map owner. No map or
register state is forced by the testbench.

The oracle checks exact retired data, the surviving map identity, allocation
source tokens, and independently prescribed consumer values. Separate compiled
RTL variants unconditionally clear integer or FP maps. Both must fail at the
ordinary post-retirement map check. These variants demonstrate that the matrix
can distinguish retiring an obsolete writer from retiring the current writer.

## Checker experiments

Both eight-entry and four-entry canonical backend suites execute all three
manifest seeds, alongside the declared premature-map-clear and stale-value
observer negatives. The existing `check-cpu09-generation.py` then compiles the
four-entry production backend and the actual isolated slot-only completion
matcher. Its old response must meet a different **accepted, incomplete** owner
in the exact same physical ROB slot. The unchanged ordinary ledger rejects the
mutant at incomplete retirement; a missing marker, unrelated assertion, timeout,
or positive banner cannot count as the intended failure.

## Evidence and reproduction

All raw run/build logs, provenance receipts, exact commands, source hashes,
parsed matrix cells and the isolated mutant texts are committed beside this file.
`results.json` is the entry point for archived validation.

```sh
python3 tools/cpu08-10-backlog.py run --cpu 9 --jobs 2
python3 tools/cpu08-10-backlog.py check --cpu 9
```

The check command validates archived evidence without a simulator. The CPU9
source/run manifest still defines the full stage campaign. These additional
backend checks do not replace whole-core UVM, inherited ISA/SMP, Linux, or formal
qualification.

The recorder snapshots the complete source inventory before running and rejects
any change during the campaign. Archive checks compare canonical build and run
fingerprints, embedded source maps and runner identities, require the exact
artifact inventory, and regenerate each reviewed matrix-mutant transformation.
The targeted validator rejection controls can be rerun with:

```sh
python3 tools/cpu08-10-test-backlog.py
```
