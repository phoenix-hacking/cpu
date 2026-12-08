# CPU14 banked-cache component

This release completes a standalone CPU14 data-cache component and its directed
qualification campaign. CPU14 remains in progress. Integration into
`cpu14_qualified_core` and the original full-stage graduation requirements remain
separate work.

## Delivered behavior

`cpu14_banked_dcache` is a nonblocking clean word cache with physically separate
banks, bounded miss-status entries, merged load waiters, and retained transaction
owners. The lower coherent memory service owns dirty data. The cache accepts
one or two array ports per bank and preserves one outstanding lower transport.

A refill and a demand compete for the addressed bank's ports. One-port banks
retain a colliding demand until it can execute. Two-port banks permit defined
write-first behavior. The testbench independently derives the expected decision
from request addresses and the configured port count.

The lower arbiter also preserves the order of an accepted, unsent bypass store.
An older held response can prevent that store from issuing. The next lower
transaction remains reserved for the store, so a younger read cannot refill
pre-store bytes under the store's new cache version.

## Qualification boundary

The [source and run manifest](banked-cache-sources.json) declares all six
configurations: one, two, and four banks, each with one and two ports. The
SystemVerilog testbench checks returned bytes, dynamic owners, transaction
conservation, bank arbitration, invalidation, stale returns, and miss merging.
Python executes the declared inventory and checks the original simulator output.

| Check | Executed scope |
| --- | --- |
| Strict RTL lint | All six bank/port configurations |
| Positive simulations | Six configurations at seeds 1 and 42: 12 passes |
| Checker controls | One exact collision-oracle failure per configuration: six accepted expected failures |
| Store ordering | Held-response intervals of one and eight cycles in every positive run: 24 checked witnesses |

Each store-ordering witness observes the actual lower write-before-read
handshakes, the returned bytes, and a subsequent cache hit. It requires exactly
one byte write, two lower reads, and one later hit while preserving unaffected
bytes. The runner rejects missing, duplicate, unchecked, or incorrectly counted
witnesses. A checker control passes only when its intended assertion fires;
a timeout or unrelated failure does not qualify.

These are finite component checks. This release does not claim full-core
integration, complete CPU14 coverage, an unbounded proof, or physical timing,
area, and power sign-off.

## Reproduce

From the repository root:

```sh
sh tools/bootstrap-cpu14.sh
make banked-cache CPU=14 JOBS=1
```

The same target is available from `cores/cpu14` as `make banked-cache`. It runs
all six lint profiles, builds each configuration, executes all 18 declared
outcomes, and validates the complete inventory and ordering witnesses. A
successful run ends with:

```text
CPU14_WAVE3_PASS positive_runs=12 checker_negatives=6 full_graduation=open
```

The target writes execution products to the ignored
`build/cpu14-banked-cache/` directory. This source release includes no new
generated execution report or archive. The separate CPU14 banked-cache workflow
runs the same campaign on GitHub.
