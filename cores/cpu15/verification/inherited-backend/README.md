# Inherited backend qualification on the CPU15 policy backend

This mapping retains the CPU14 inherited fixture's staged-producer-to-durable
acknowledgment and original CPU13 assertions. The instantiated DUT is the
published `cpu15_policy_backend`, not a CPU14 backend behind a renamed wrapper.
Value speculation, runahead restore and CPU14 predictive operand promises are
disabled in this isolated compatibility fixture. The four delivery profiles
retain the original one-durable-write-port contract.

- `backend-matrix`: original rename, PRF generation and ownership, dependencies,
  and late-result matrix.
- `fusion-backend`: original pair allocation, recovery, durable completion and
  fusion coverage checker.
- `unit`: original wide issue, retirement, precise recovery and free-list
  checks, including the exact lifetime and recovery-leak checker negatives.

The mapping selects 32 original contracts across the three tiers, two positive
seeds, and centralized, banked, clustered and steered profiles. Each published
tier archive is independently accepted; absent archives do not count as passes.
The archive preserves raw simulator logs, exact original commands and result
identities, source hashes and build/binary digests. It does not include or
execute the simulator binaries during archive validation.

```sh
sh tools/bootstrap-cpu14.sh
python3 tools/cpu15-inherited-backend.py inventory
# Only run a missing or changed tier; validated local runs are reused.
python3 tools/cpu15-inherited-backend.py run --tier fusion-backend --jobs 2
# Check committed evidence without building or running the CPU.
python3 tools/cpu15-inherited-evidence.py validate backend --tier fusion-backend
python3 tools/test-cpu15-inherited-evidence.py backend fusion-backend
```

This exercises the changed policy backend only. It does not qualify an
unpublished selective-replay derivative, the integrated CPU15 cores, Linux,
or CPU15 graduation.

## Reusing prior component evidence

The [component reuse ledger](component-reuse.json) independently revalidated
162 positive and 33 exact checker-negative archived isolated component outcomes.
The audit checks source/build identities, original contracts, receipts and raw
logs without compiling or rerunning the fixtures. They remain original
component outcomes and earn no new CPU15 execution or integration credit.

```sh
python3 tools/cpu15-inherited-component-audit.py validate
```
