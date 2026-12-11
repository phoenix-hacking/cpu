# CPU15 inherited compatibility

The [aggregate ledger](inherited-compatibility.json) accounts for each of the
2,451 original CPU14 inherited compatibility outcomes exactly once. It
preserves 195 source-identical isolated component outcomes at their original
scope and verifies 2,256 canonical outcomes on the CPU15 policy design.
The 16 separate native width outcomes bring the total accounted for to
2,467. No earlier completed test was rerun to create this index.

| Scope | Positive outcomes | Expected negatives | Execution |
| --- | ---: | ---: | --- |
| Isolated unchanged components | 162 | 33 | Reused from source-identical archive |
| Standalone backend | 24 | 8 | CPU15 policy backend across four profiles |
| Two-hart software and coherent replay | 192 | 24 | CPU15 policy core across four profiles |
| Native single-hart | 280 | 8 | CPU15 policy core across four profiles |
| Inherited UVM | 1,632 | 88 | CPU15 policy core across four profiles |
| Separate width supplement | 8 | 8 | CPU15 policy core across four profiles |

The [UVM aggregate ledger](inherited-uvm/aggregate-ledger.json) records
144/144 ordinary coverage bins in every delivery profile after including the
width supplement, with no illegal-bin hits. Those are completed inherited
compatibility bins, not a whole-CPU coverage percentage.

```sh
python3 tools/cpu15-inherited-compatibility.py validate
```

This command checks the published index and its bound ledgers without
running any simulator. Large raw archives are pinned by SHA-256 in their
own ledgers; the corresponding archive validators can check those bytes
separately. CPU15 value prediction and runahead are disabled in the inherited
compatibility mapping. The exact final selective-replay and rollover
configuration, inherited Linux/VM assessment and remaining recovery and
measurement requirements are outside this result. **CPU15 graduation remains
open.**
