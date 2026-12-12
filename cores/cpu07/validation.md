# CPU7 executed verification

> This record describes the earlier implementation. See [independent builds and verification](../../docs/standalone.md) for the current source sets and reruns.

This record is generated from source-bound executable, log and coverage manifests. A changed input, missing campaign, unexpected fatal or empty checker invalidates it. The source hashes identify the measured files; the base revision is not a claim that an uncommitted snapshot was already published.

**Result:** 19 declared runs accepted; UVM ordinary covergroup bins **86/98**. These are explicit environment goals, not a percentage of processor correctness. Formal, ISA-certification and physical implementation closure are not claimed.

## Executed campaigns

| Run | Result | Observed checks and work |
|---|---|---|
| `fast-seed-1` | pass | cases=36, events=5574, pairs=1374, predictions=3706, recoveries=284, branches=504, compressed=324, straddles=144, loads=21, stores=55, muldiv=144, traps=9, bus_checks=4700, permission_checks=71816, held=663, physical_errors=2, seed=1 |
| `fast-seed-42` | pass | cases=36, events=5574, pairs=1379, predictions=3701, recoveries=284, branches=504, compressed=324, straddles=144, loads=21, stores=55, muldiv=144, traps=9, bus_checks=4695, permission_checks=71874, held=758, physical_errors=2, seed=42 |
| `fast-no-stalls` | pass | cases=36, events=5574, pairs=1376, predictions=3704, recoveries=284, branches=504, compressed=324, straddles=144, loads=21, stores=55, muldiv=144, traps=9, bus_checks=4698, permission_checks=63552, held=0, physical_errors=2, seed=1 |
| `fast-long-delay` | pass | cases=36, events=5574, pairs=1378, predictions=3702, recoveries=284, branches=504, compressed=324, straddles=144, loads=21, stores=55, muldiv=144, traps=9, bus_checks=4696, permission_checks=97698, held=728, physical_errors=2, seed=20261205 |
| `unit` | pass | pairing_checks=119308, predictor_checks=14236, hint_checks=48, lookups=498, resolutions=495, stale=4, cancellations=2, resets=2 |
| `cpu07_smoke_test-seed-1` | pass | programs=2, completed=2, reset_epochs=0, events=452, pairs=98, straddles=96, predictions=214, predictor_checks=11024, coherence_checks=393 |
| `cpu07_smoke_test-seed-42` | pass | programs=2, completed=2, reset_epochs=0, events=452, pairs=98, straddles=96, predictions=214, predictor_checks=11402, coherence_checks=393 |
| `cpu07_pairing_test-seed-1` | pass | programs=6, completed=6, reset_epochs=0, events=1334, pairs=300, straddles=96, predictions=1034, predictor_checks=32250, coherence_checks=1190 |
| `cpu07_pairing_test-seed-42` | pass | programs=6, completed=6, reset_epochs=0, events=1334, pairs=300, straddles=96, predictions=1034, predictor_checks=32486, coherence_checks=1190 |
| `cpu07_prediction_test-seed-1` | pass | programs=8, completed=8, reset_epochs=0, events=3004, pairs=852, straddles=0, predictions=2152, predictor_checks=57034, coherence_checks=2584 |
| `cpu07_prediction_test-seed-42` | pass | programs=8, completed=8, reset_epochs=0, events=3004, pairs=852, straddles=0, predictions=2152, predictor_checks=56614, coherence_checks=2584 |
| `cpu07_memory_test-seed-1` | pass | programs=3, completed=3, reset_epochs=0, events=420, pairs=142, straddles=0, predictions=278, predictor_checks=11454, coherence_checks=332 |
| `cpu07_memory_test-seed-42` | pass | programs=3, completed=3, reset_epochs=0, events=420, pairs=141, straddles=0, predictions=279, predictor_checks=10502, coherence_checks=333 |
| `cpu07_fault_test-seed-1` | pass | programs=3, completed=3, reset_epochs=0, events=76, pairs=6, straddles=0, predictions=70, predictor_checks=2824, coherence_checks=100 |
| `cpu07_fault_test-seed-42` | pass | programs=3, completed=3, reset_epochs=0, events=76, pairs=6, straddles=0, predictions=70, predictor_checks=2834, coherence_checks=100 |
| `cpu07_reset_test-seed-1` | pass | programs=4, completed=2, reset_epochs=2, events=490, pairs=174, straddles=0, predictions=320, predictor_checks=9220, coherence_checks=362 |
| `cpu07_reset_test-seed-42` | pass | programs=4, completed=2, reset_epochs=2, events=490, pairs=174, straddles=0, predictions=320, predictor_checks=9338, coherence_checks=362 |
| `cpu07_mutation_test-seed-1` | expected failure | expected_fatal=CPU07_DIFF, fatal_records=1 |
| `cpu07_saved_history_mutation_test-seed-1` | expected failure | expected_fatal=CPU07_PREDICTOR_CONTEXT, fatal_records=1 |

## Functional coverage

Ordinary bins: 86/98. Ignored bins: 0; illegal bins: 0 (zero hits required). Only positive UVM runs contribute.

Unhit ordinary goals remain open:

- `cores/cpu07/verification/uvm/cpu07_uvm_pkg.sv::cpu07_uvm_pkg::cpu07_coverage::pairing_cg.reason.reason[2]`
- `cores/cpu07/verification/uvm/cpu07_uvm_pkg.sv::cpu07_uvm_pkg::cpu07_coverage::pairing_cg.reason.reason[3]`
- `cores/cpu07/verification/uvm/cpu07_uvm_pkg.sv::cpu07_uvm_pkg::cpu07_coverage::pairing_cg.reason.reason[7]`
- `cores/cpu07/verification/uvm/cpu07_uvm_pkg.sv::cpu07_uvm_pkg::cpu07_coverage::predictor_cg.history.history[12]`
- `cores/cpu07/verification/uvm/cpu07_uvm_pkg.sv::cpu07_uvm_pkg::cpu07_coverage::predictor_cg.history.history[8]`
- `cores/cpu07/verification/uvm/cpu07_uvm_pkg.sv::cpu07_uvm_pkg::cpu07_coverage::predictor_cg.history.history[9]`
- `cores/cpu07/verification/uvm/cpu07_uvm_pkg.sv::cpu07_uvm_pkg::cpu07_coverage::predictor_cg.ras_depth.depth[3]`
- `cores/cpu07/verification/uvm/cpu07_uvm_pkg.sv::cpu07_uvm_pkg::cpu07_coverage::predictor_cg.ras_depth.depth[4]`
- `cores/cpu07/verification/uvm/cpu07_uvm_pkg.sv::cpu07_uvm_pkg::cpu07_coverage::predictor_cg.ras_depth.depth[5]`
- `cores/cpu07/verification/uvm/cpu07_uvm_pkg.sv::cpu07_uvm_pkg::cpu07_coverage::predictor_cg.ras_depth.depth[6]`
- `cores/cpu07/verification/uvm/cpu07_uvm_pkg.sv::cpu07_uvm_pkg::cpu07_coverage::predictor_cg.ras_depth.depth[7]`
- `cores/cpu07/verification/uvm/cpu07_uvm_pkg.sv::cpu07_uvm_pkg::cpu07_coverage::predictor_cg.ras_depth.depth[8]`

## Scope and remaining obligations

- Two eligible ALU operations can write back and retire in order in one cycle. The common engine still serializes major execution phases; this is not a fully overlapped two-IPC pipeline or a frequency/PPA claim.
- The tagged BTB, bimodal/gshare counters and checkpointed RAS drive a real next-group fetch slot. One outstanding prediction context makes token/history ownership and recovery explicit.
- The CPU7 instruction campaign independently models RV64 integer/M/C behavior, paired retirement and coherent byte effects. The inherited F/D and privilege units retain CPU5/CPU6 campaigns; CPU7 does not claim every FP/privilege-by-dual-issue cross.
- The width experiment compares the same program, active-hart count and timing conditions with pairing enabled/disabled. It demonstrates this implementation only, not general superscalar IPC.
- SMP Linux, exhaustive predictor/permission crosses, formal recovery/liveness proof and physical timing closure remain graduation work.

## Reproduce

```sh
make regress CPU=7
make coverage CPU=7
make report CPU=7
```

See [implementation contract](verification/contract.md), [executable mapping](verification/tests.md), [machine-readable evidence](verification/evidence/summary.json) and the [stage graduation plan](verification.md).
