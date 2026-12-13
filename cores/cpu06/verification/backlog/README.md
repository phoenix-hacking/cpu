# CPU6 reservation and checker evidence

The direct fabric campaign observes 60 LR/SC cells: both owner harts, lower W /
upper W / D, and ten interference classes. It runs at `(seed, maximum delay)`
settings `(1,0)`, `(42,7)`, and `(257,31)`, retaining 180 observed cells in total.
Each cell checks the first SC outcome and a successful fresh LR/SC after
interference stops under the fixture's finite fair-service policy.

Interference includes same-address writes, writes elsewhere in the reservation
granule, writes in a separate granule, peer AMOs, architectural reservation clear,
SC address/width mismatch, quiesce, and a peer read. The fixture's independent
byte ledger and permission monitor also check all nine AMOs in both widths,
dirty interventions, cache invalidations and error recovery. **CPU06-V006 stays
open:** this reservation product does not enumerate its complete AMO / granule /
ownership-transition cross.

`uvm/` retains the separately rebuilt native UVM suite: ten passing runs, three
intentional checker rejections, and all 57 defined ordinary bins hit by positive
runs only. Exact required rejections are:

| Diagnostic | Deliberately corrupted observation |
|---|---|
| CPU06_DIRTY_VALUE | stale dirty data |
| CPU06_PERMISSION | incompatible permission after ownership grant |
| CPU06_PROTOCOL | duplicate response with no new accepted owner |

These checked controls close CPU06-G003. They establish checker sensitivity to
these mistakes; they are not production RTL defects or formal protocol proofs.
The full source snapshots, raw logs and positive coverage databases are retained.

```sh
export VERILATOR_SOLVER="$PWD/.tools/python/bin/z3 --in"
python3 tools/cpu04-07-backlog.py run --cpu 6
python3 tools/cpu06-backlog-uvm.py run
python3 tools/cpu04-07-backlog.py check --cpu 6
python3 tools/cpu06-backlog-uvm.py check
```

Archive checks need neither simulation binaries nor a solver. Rebuilding UVM
requires the repository's pinned Verilator, UVM and Z3 setup.
