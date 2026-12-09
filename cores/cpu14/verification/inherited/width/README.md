# Separate width supplement

The supplement compiles its own top and harness while using the canonical
inherited UVM packages, ISA oracle, coverage definitions, and original two
wide-straddle programs. Each positive run must retire exactly 196 checked
records: 98 in each original program. Four delivery profiles and two seeds
produce eight positive outcomes. Each profile also has an exact architectural
value corruption and an exact external operand corruption, yielding eight
separate expected UVM failures.

The harness changes only the public `commit_ready` and `single_step` inputs. It
periodically fills the window, then alternates single retirement and normal
retirement. It never edits DUT internal state, generated instructions, accepted
transaction data, coverage counters, or the canonical harness. This schedule is
intended to exercise compressed instructions in allocation lanes four and five
and a five-instruction dispatch group. Completion requires the actual native
coverage union to hit all 144 defined ordinary bins in each delivery profile.
Canonical and supplemental hit counts remain separately visible.

```sh
export VERILATOR_SOLVER="$PWD/.tools/python/bin/z3 --in"
python3 tools/cpu14-inherited-optimized.py --width build --jobs 1
python3 tools/cpu14-inherited-optimized.py --width run --resume
python3 tools/cpu14-inherited-width.py archive
python3 tools/cpu14-inherited-width.py union
python3 tools/cpu14-inherited-width.py validate-union
```

The read-only `validate_archive()` and `validate_union()` APIs permit graduation
checks with the build directories absent. `validate_union(canonical,
supplemental)` accepts the results of the two complete archive validators, so a
parent checker can verify each raw database once and then validate the stored
union without a redundant second reconstruction.
