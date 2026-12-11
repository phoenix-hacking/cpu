# Inherited UVM pilot on CPU15

The unchanged CPU14/CPU13 UVM fixtures now instantiate the actual six-wide
CPU15 policy core through the published compatibility adapter. CPU15
speculation is disabled in this mapping. The native Verilator host build
uses the inherited hot-O1/slow-O0 recipe and pinned Accellera UVM and Z3.
Architectural checks, stimuli, seeds and required fatal IDs are unchanged.

The [accepted pilot](pilot-evidence.zip) contains four smoke executions (one
per delivery profile) and eight exact checker-negative executions (one
external value fault and one internal fusion ownership fault per profile).
Every positive result preserves its full, lossless native Verilator coverage
database; the archive validator reconstructs the exact bytes and checks that
no positive database hits an illegal functional bin. These are 12 explicitly
selected outcomes from the 1,720-outcome UVM inventory, not closure of that
inventory or qualification of the final selective-replay core.

```sh
python3 tools/cpu15-inherited-uvm.py inventory
python3 tools/cpu15-inherited-uvm-pilot-evidence.py validate
```
