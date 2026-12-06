# CPU10 executable verification

The [manifest](sources.json) declares the exact source lists, runs, expected negatives and nonvacuity gates. The [backend mapping](backend-tests.md) records CPU10-V001–V012, independent allocation histories, separate integer/FP ownership partitions, old-source protection, free-list snapshot-leak lineages, nested recovery and reuse before late response. Read the [implementation contract](contract.md) before interpreting the evidence.

Both 36/36 and 33/33 physical-register configurations run seeds 1, 42 and 257 with eight ROB entries. Each must hit all twelve groups (`scenarios=4095`), both snapshot-reuse lineages, nested recoveries, integer/FP exhaustion, protected old consumers, held requests, result contention, precise faults and reset. These are observed simulation obligations, not formal proof over arbitrary lifetime histories.

Full-core tiers run the shared scheduling program corpus and inherited RV64/SMP software against actual `cpu10_core` and `cpu10_smp` instances. The iterative-MDU tier uses independent wide SV arithmetic; backend unit packets use synthetic values to isolate ownership. Numerical FP semantics are checked by the bounded inherited golden corpus. These distinct oracle boundaries are preserved in the [shared campaign explanation](../../cpu08/verification/tests.md).

## UVM

[cpu10_uvm_pkg.sv](uvm/cpu10_uvm_pkg.sv) provides CPU10 test classes using the shared real Accellera UVM environment. Sixteen positive classes at two seeds cover the inherited ISA plus versions, branch recovery, pressure, FP namespaces, conservative memory, precise faults, reset and compressed straddles. The passive dependency ledger reconstructs source versions from accepted operations, checks readiness and values at issue, and requires retirement to consume the oldest completed live owner. The independent interpreter decodes actual program bytes separately.

An independent ISA preview authorizes head stores, LR/SC and AMOs. A separate byte ledger tracks when their successful effects become visible, including intervals before the retirement trace under backpressure. Thus memory visibility and architectural commitment have explicit, different observation points.

| Negative | Required exclusive rejection |
|---|---|
| UVM retirement result corruption | `CPU10_ARCH_VALUE` |
| UVM captured dependent operand corruption | `CPU10_SOURCE_VALUE` |
| Prematurely free a noncurrent physical source in the checker observation | `CPU10_LIFETIME` |
| Lose a recovered free location in the checker observation | `CPU10_RECOVERY_LEAK` |

The last two use the canonical unit binary. The runner requires exit 1, exactly the expected fatal and matching same-line stop, and no positive marker. UVM negatives use the separate exact UVM-summary policy. Unrelated failures do not count as successful detection; negative coverage is excluded. These are checker-observation experiments, not injected RTL defects.

## Run and assess

```sh
make -C cores/cpu10 unit-test
make -C cores/cpu10 test SEED=42
make -C cores/cpu10 uvm TEST=cpu10_pressure_test SEED=42
make regress CPU=10
make coverage CPU=10
make report CPU=10
```

The [validation record](../validation.md) retains all canonical source/log fingerprints, executed observations, ordinary unhit bins and illegal-bin counts. Optional move elimination is disabled and cannot receive aliasing-closure credit. The [graduation plan](../verification.md) still requires formal obligations, broader crosses and platform/physical evidence beyond these executed learning milestones.


Side-effect authorization is consumed once per dynamic serial owner. The UVM
serial program also executes a store/load in byte-backed uncached space;
nonvacuity checks require both the independent authorization and the direct
physical write to be observed. Dirty-line evictions compare against the
visibility ledger, while an outstanding direct store compares against its
independently predicted effect. Actual device semantics are exercised by the
separate platform/SMP demonstrations.
