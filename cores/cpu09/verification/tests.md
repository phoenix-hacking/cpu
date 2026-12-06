# CPU9 executable verification

The [source/run manifest](sources.json) is authoritative. The [backend test mapping](backend.md) documents CPU09-V001–V012, the independent dynamic dependency graph, exact same-edge source cases, nested branch recovery and reused-slot late responses. Normal unit campaigns use eight entries; `unit-small` uses four. Each configuration runs seeds 1, 42 and 257 with exact scenario/configuration gates and minimum observed work.

The stage additionally runs the same real scheduling programs, inherited 23-program RV64 campaign, independent iterative-MDU arithmetic test, and actual coherent two-hart software as CPU8, instantiated with `cpu09_core`/`cpu09_smp`. These execute at the CPU9 boundary; linking to an older stage's results is not used as a substitute for running them. The [shared campaign description](../../cpu08/verification/tests.md) explains each tier and the common UVM observation contract.

## UVM and checker negatives

The CPU9 test classes in [cpu09_uvm_pkg.sv](uvm/cpu09_uvm_pkg.sv) reuse the real Accellera UVM environment with the CPU9 DUT. Sixteen positive classes run at seeds 1 and 42: inherited integer/atomic/compressed/FP/CSR/memory/fault behavior, reset, version streams, control recovery, pressure, FP versions, conservative memory, precise faults and fetch straddles. Passive monitors check architectural retirement, bus ownership and values, and captured source identities/operands. Pressure tests require observed occupancy and dual retirement; recovery and reset tests have their own work gates.

The memory checker clones the independent ISA state before a side-effecting head request, authorizes the command/address/mask/data and tracks successful visible effects separately from the later architectural retirement event. The clone does not mutate the live reference model. This permits legitimate pre-retirement store visibility under commit stalls while checking it independently.

| Negative | Required exclusive rejection |
|---|---|
| UVM retirement value corruption | `CPU09_ARCH_VALUE` |
| UVM dependent operand corruption | `CPU09_SOURCE_VALUE` |
| Standalone premature producer-map clear observation | `CPU09_MAP_CLEAR` |
| Standalone stale result substituted after exact ROB-slot reuse | `CPU09_STALE_VALUE` |

UVM negatives require the intended UVM fatal, zero UVM errors, no positive completion marker and a normal UVM `$finish` exit. Standalone negatives require simulator exit 1, one exact expected `%Fatal`, its matching same-location `Verilog $stop`, and no pass marker. An unrelated assertion, timeout, signal or extra error fails the campaign. None contributes successful coverage. These experiments corrupt checker observations; they are not DUT RTL mutants.

## Run

```sh
make -C cores/cpu09 test SEED=42
make -C cores/cpu09 unit-test
make -C cores/cpu09 uvm TEST=cpu09_versions_test SEED=42
make regress CPU=9
make coverage CPU=9
make report CPU=9
```

The [validation record](../validation.md) reports every canonical run, source fingerprint, functional bin and open goal. Backend scenario completion does not establish all formal proofs or cross-product coverage in the [graduation plan](../verification.md).


Side-effect authorization is consumed once per dynamic serial owner. The UVM
serial program also executes a store/load in byte-backed uncached space;
nonvacuity checks require both the independent authorization and the direct
physical write to be observed. Dirty-line evictions compare against the
visibility ledger, while an outstanding direct store compares against its
independently predicted effect. Actual device semantics are exercised by the
separate platform/SMP demonstrations.
