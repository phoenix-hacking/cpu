# CPU2 full-core physical timing experiment

This archive supplies the physical timing evidence required by the **original**
CPU02-G008 interaction, and therefore by CPU02-G007 graduation. It is an actual
standard-cell physical experiment on production RTL. It does not change the
requirement into an RTL-only obligation.

## Implemented design and technology

`cores/cpu02/rtl.f` supplies all five production SystemVerilog sources to native
Yosys `read_slang`. The top is `cpu02_core`, with its original `RESET_PC=0`.
No observer ports, formal cutpoints, reduced counters, substituted datapaths,
or omitted trace/debug outputs are used. The mapped design has 13,841 cells,
including 3,389 resettable registers. All 27 top-level ports and 1,914 port bits
remain, including the 368-bit retirement record and 1,144-bit debug record.
The register file is implemented with the mapped standard cells, not an
uncharacterized black-box memory.

The library is Nangate Open Cell Library PDKv1.3_v2010_12.Apache.CCL, typical
corner, 1.10 V and 25 C. Its Liberty time/capacitance units are **ns and fF**.
The library, technology/cell LEFs, layer RC setup and track definitions come
from the exact OpenROAD-flow-scripts commit recorded in `technology.json`.
That file also records public URLs, byte counts and SHA-256 checksums.
The [upstream description](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts/blob/04b48927974a6dc4a3a85e4dd5a085682ff72d0d/flow/platforms/nangate45/README.md)
explicitly identifies the library as **non-manufacturable research technology**;
its [license](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts/blob/04b48927974a6dc4a3a85e4dd5a085682ff72d0d/flow/platforms/nangate45/LICENSE)
is Apache 2.0.

Tools are `pyosys==0.71.post40` (Yosys 0.71+40, `83320dc12`) and the official
OpenROAD prebuilt `v2.0-17598-ga008522d8`, full commit
`a008522d88b669ac4c985609533cf5a3d2649222`. That OpenROAD revision pins OpenSTA
`aa598a2f14c5c142e90391a69988523505e7db3d`. The binary package and two isolated
Debian runtime dependencies are hash-pinned. Toolchains and downloaded PDK
files stay outside git; reproducible commands and the resulting design,
parasitic-annotation inventory and measurement evidence are committed.

## Declared experiment

| Item | Constraint or implementation |
|---|---|
| Clock | 20.000 ns period, ideal clock network; 50 MHz qualification point, not an Fmax claim |
| Clock uncertainty | 0.100 ns setup, 0.020 ns hold |
| Clock/input transition | 0.050 ns |
| All 70 data input bits | 0.200 ns minimum and 0.500 ns maximum external input delay |
| All 1,842 output bits | 0.000 ns minimum and 0.500 ns maximum external output delay; 5.000 fF load per bit |
| Reset | Fixed inactive after reset; sole false-path input; asynchronous reset release is excluded |
| Floorplan | 35% initial utilization, square aspect ratio, 5 µm core margin, standard Nangate placement site |
| Placement | Pin-placement seed 42, metal3 horizontal/metal2 vertical pins, 0.45 global target density, ten initial-placement iterations, detailed legalization |
| Physical repair | Input/output buffering and two cell-sizing/buffering/legalization passes with 20% slew/capacitance margins |
| Signal wire model | Pinned upstream metal3 RC, estimated from the actual placed cells and nets |

The implementation is legally placed and the qualified design must have no
reported slew, capacitance or fanout violations. The analysis reads the
archived **DEF**, rather than a behavioral timing model. It records worst max
and min paths to every constrained register-data and output endpoint, along
with detailed critical paths. `results.json` and the raw logs contain the
measured numbers; the validator derives those numbers again from the logs and
per-endpoint TSV archives.

## Measured results

The clean run of the committed flow reports the following values. Setup and
hold inventories each include **5,173 endpoints**: 3,389 register-data pins and
1,784 nonconstant output bits.

| Executed scenario | Worst setup slack | Worst hold slack | Qualification result |
|---|---:|---:|---|
| Nominal 20.000 ns clock | +16.121048 ns | +0.074435 ns | Pass; zero endpoint and slew/capacitance/fanout violations |
| Tight 0.200 ns clock | −3.678953 ns | +0.074435 ns | Expected failure; all 5,173 setup endpoints violate |
| Missing I/O budgets | +16.186378 ns | +0.074435 ns | Expected failure; 70 input and 1,784 changing-output delay declarations are missing |
| Four-times signal-wire R and C | +11.627194 ns | +0.079870 ns | Sensitivity observed; 377 library-limit violations also reject this perturbation as a qualified corner |
| Restored nominal constraints | +16.121048 ns | +0.074435 ns | Pass; exactly reproduces nominal metrics and coverage |

Nominal total negative slack is zero. The 19.800001 ns setup-slack change in the
tight-clock case equals the commanded 19.800 ns period change to reporting
precision. The parasitic check finds no partially unannotated driver; all
loaded signal drivers have estimated RC. Its 3,337 unannotated drivers consist
of the ideal clock and 3,336 unused cell-output nets without a connected sink,
which the validator checks individually against the placed DEF.

### Reviewed no-path outputs

The only allowed `check_setup` unconstrained endpoints are 58 bits proven
constant zero in the synthesized production netlist: `dmem_req_addr_o[1:0]`,
`trap_cause_o[31:4]`, and `retire_o[205:178]` (the corresponding high trap-cause
bits). They do not carry changing data. Their exact sorted inventory is
derived by the synthesis worker and stored in `mapped-summary.json`.
No data-input delay, nonconstant output path or register clock is excluded.
The validator requires every other register-data/output endpoint in both
setup and hold inventories and rejects any additional unconstrained endpoint.

## Sensitivity, failure and repair

Every scenario reuses the same placed DEF and cell library.

1. **Nominal:** the declared 20 ns/explicit-I/O constraints must pass all
   endpoint setup/hold checks and the library slew/capacitance checks.
2. **Tight clock:** the clock becomes 0.200 ns. Actual STA must report negative
   setup slack and violating endpoints. The WNS difference must equal the
   19.800 ns clock-period change within reporting precision.
3. **Missing I/O constraints:** actual `check_setup` must report the missing
   external timing budgets. A favorable internal WNS cannot qualify this case.
4. **Four-times wire RC:** signal resistance and capacitance are both multiplied
   by four while cells and placement remain identical. STA must show a worse
   setup result. This is a sensitivity experiment, not another passing corner.
5. **Repaired:** restoring the exact nominal constraints must reproduce all
   nominal metrics and coverage.

The checker also rejects stale source/library binding, missing process records,
altered logs/artifacts, omitted coverage, manufactured passing-negative metrics
and altered scope. These archive controls complement the real STA negatives;
they do not substitute for them.

## Reproduction

Install the pinned native Yosys wheel into a disposable tool directory:

```sh
python3 -m pip install --no-cache-dir --target /tmp/cpu2-pyosys pyosys==0.71.post40
python3 tools/cpu02-backlog6-physical.py run \
  --cache /tmp/cpu2-physical-tools \
  --work /tmp/cpu2-physical-build \
  --yosys-pythonpath /tmp/cpu2-pyosys
python3 tools/cpu02-backlog6-physical.py check
python3 tools/cpu02-backlog6-physical.py self-test
python3 tools/cpu02-backlog6-qualification.py run
python3 tools/cpu02-backlog6-qualification.py check
```

`run` verifies all downloaded file hashes, synthesizes the production top,
places/repairs it, runs the five real STA scenarios and rebuilds the evidence.
The OpenROAD package requires ordinary compatible Linux runtime libraries;
its two additional pinned dependencies are extracted into the isolated cache.
`check` and `self-test` require only Python and the committed files. Qualification
`run` creates reviewable ledger-row proposals; `bind` is the explicit integration
step after the complete evidence is available.

The archive contains compressed mapped/placed Verilog and DEF,
complete per-endpoint max/min results, raw process logs, the exact SDC/Tcl
programs, technology/tool provenance and a source-bound result manifest.
Every STA process recomputes placement-based RC from the exact DEF and pinned
layer definitions. Its full parasitic-annotation inventory must show that the
only unannotated drivers are the declared ideal clock and unloaded cell
outputs; the validator checks that each such output has no connected sink
in the archived DEF. No loaded signal driver may be unannotated. This placement model is not a
routed/extracted SPEF, and no such extraction is represented in the archive.
The transient OpenDB database and downloaded binaries are reproducible build
products outside git.

## Limits of the evidence

This is single-corner, pre-CTS, placement-based static timing. It does not
establish routed/extracted timing, clock skew after CTS, OCV/multicorner timing,
reset recovery/removal or asynchronous reset release, external memory timing
beyond the declared interface budgets, DRC/LVS/manufacturability, power/IR drop,
or a silicon frequency guarantee. The gate closes the original requirement
for **physical timing evidence** with this explicit scope. The separate formal
archive describes its reduced theorems; neither archive claims unrestricted
ISA or platform signoff.
