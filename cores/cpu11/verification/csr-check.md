# CPU11: check the actual final CSR state

This is a bounded verification addition to the memory-speculative CPU11 core.
It compares the hardware's exposed CSR snapshot with the independently authored
SystemVerilog architectural model after every completed program. The existing
instruction-by-instruction, bus-side-effect and cross-policy checks remain active.

## Why this check is needed

Two correct reference executions can have identical final CSR state while a
hardware CSR is wrong. The previous cross-policy comparison established that the
reference outcomes agreed; it did not directly compare every exposed DUT CSR.
A wrong retirement-counter increment or unobserved trap-state update could
therefore escape unless a later instruction read that register.

The new check copies `csr_state_o` from the actual core and compares the complete
packed state with `model.state`. This includes `minstret`, privilege, machine and
supervisor trap state, status and interrupt registers, counter controls, `fcsr`,
Sv39 configuration, and all sixteen PMP configuration/address entries.

Only `mcycle` is normalized. This experiment compares architectural final state
across different memory delays and execution schedules; it does not establish
cycle-counter timing equivalence. `minstret` is still compared exactly.

## Sampling and completion

The service updates its CSR registers on the rising edge that registers the
retirement observation. The bench checks that retirement after nonblocking
updates and advances the independent model. It compares final state on the
following falling edge, after terminal trap updates and FP flags have settled.

Every completed case must contribute exactly one successful `csr_checks`
observation. A zero count or a count different from `tests` is a simulator fatal.
The focused report also checks exact case counts, commands, binaries, source
fingerprints and log identities; merely exiting successfully is insufficient.

## Executed result

| Campaign | Configurations | Completed programs | Compared architectural events |
|---|---:|---:|---:|
| CPU11 scheduling and memory policies | 4 | 300 | 29,316 |
| Inherited RV64/FP/CSR/atomic/fault programs on CPU11 | 4 | 92 | 12,228 |
| Focused nonzero-FCSR and terminal-trap control | 1 | 1 | 27 |
| **Positive total** | **9** | **393** | **41,571** |

The four standard configurations use seeds 1 and 42 with maximum delay 7,
seed 1 with delay 0, and seed 20261206 with maximum delay 31. The scheduling
campaign executes all three memory policies and requires fifty cross-policy
architectural comparisons per configuration. Each inherited campaign executes
23 programs, including all five FP rounding variants and six fault variants.

The focused control uses profile 5, which writes `frm=3` and all five FP flags,
producing `fcsr=0x7f` before its terminal EBREAK. The matching negative run uses
the **same executable and identical arguments**, with `+CSR_NEGATIVE` added.
That switch flips one bit of the actual sampled `minstret` copy immediately
before the ordinary comparison. It changes neither DUT nor expected state.
The run produced exactly one `CPU11_FULLCORE_CSR` fatal and no positive marker.
This is a checker-sensitivity experiment, not a mutation of the CPU RTL.

The [machine-readable result](evidence/csr-state.json) records the exact sources,
binaries, positive runs and negative-control hashes. The dedicated GitHub job
preserves the executable and provenance artifacts needed to inspect the run.

## Reproduce only this workload

```sh
make bootstrap
make -C cores/cpu11 csr-check JOBS=2
```

This builds and runs only CPU11's fast and inherited tiers, then executes the
focused positive/negative pair. To reuse already validated canonical results:

```sh
python3 cores/cpu11/verification/check-csr-state.py
```

The latter command rejects stale or missing prerequisites and regenerates the
focused evidence record. Final-state comparison does not prove every transient
CSR update, every memory-order interaction, formal properties, OS qualification,
or full CPU11 graduation. Those obligations remain in
[the original stage plan](../verification.md) and
[the requirement matrix](requirements.json).
