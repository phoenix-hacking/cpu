# Current CPU15 qualification index

The executable entrypoint is:

```sh
make -f cores/cpu15/current.mk validate
```

It independently revalidates each named source-bound campaign and checks the
aggregate certificate against the exact current companion files. Use `report`
to regenerate this index only after all campaigns pass. Use the individual
Make targets to execute new simulations or proofs. `verify` executes every
listed campaign before writing the index.

This index keeps results at their actual boundaries: component tests,
instruction-executing explorer tests, full-core architectural tests, reset
tests, and bounded adapter proofs are not interchangeable correctness counts.
Every campaign contains an intentional real-RTL mutation or retained exact
checker negative. An archive validation result rechecks previously executed
products; it is not a new simulation or external execution attestation.

The current-policy additions have separate executable targets:

| Target | Actual qualification boundary |
|---|---|
| `confidence` | Production predictor capacities 1/4/16 crossed with thresholds 1/2/3, real loads/consumers, architectural and committed-history oracles. |
| `policy-uvm` | Accellera UVM on the policy core, inherited four/six-wide architectural/reset programs, and actual prediction-consumer/coherence-probe products. |
| `policy-recovery` | Software policy state, runahead-state resets, repeated active-prediction warm epochs and retained external owners. |
| `evaluation` | Four identical-program mechanism variants, four workloads, actual parameter sweeps, architectural traces and defined traffic/usefulness/activity measurements. |

The maintained [integration boundaries](integration-boundaries.md) distinguish
reachable recovery combinations, source-level exclusions, bounded provider
assumptions and the remaining whole-stage obligations. The current implementation
uses one policy-core family; a parameter sweep is not automatically coverage of
all other configurations. A new campaign is accepted only when its current
source-bound certificate and archive both validate.

The current CI workflow freshly executes eleven native campaign jobs and the
separate bounded adapter proof, then assembles all twelve artifacts. It removes
published receipts before execution, requires both receipt files for every
campaign, and revalidates the combined index and curriculum links. Missing or
failed jobs cannot be replaced by a checked-in passing receipt in that aggregate.

The original CPU15 requirements and CPU14 graduation inputs are preserved.
Those historical source-bound inputs include the original root README and
curriculum manifest, which predate the CPU15 implementation. The current
[status](../../../../CPU15_STATUS.md) and [remaining obligation ledger](remaining.json)
are the maintained progress views. Historical `not_implemented` metadata must
not be interpreted as the state of these later scoped implementations.

`graduation` deliberately reports the outstanding full-stage obligations and
returns nonzero. Passing current campaigns cannot silently graduate CPU15.
The supplement describes finite verified behavior and names remaining work
without weakening or replacing an original requirement.

The [inherited obligation inventory](inherited/README.md) separately maps all
2,451 preserved CPU14 inherited outcomes and the 16-outcome width supplement.
It records exact tiers, profiles, processor adapters, retained source hashes and
the actual prior software level. `make -f cores/cpu15/current.mk inventory`
recomputes that read-only inventory. Both `report` and `validate` require it and
bind its files. It supplies no new native execution credit and is not a
thirteenth qualification campaign.

That inventory describes the highest software actually executed in the retained
corpus. It does not waive the original CPU15 plan's cumulative Linux/VM and
assessment obligations; a preserved M/S/U synchronization test is not an OS boot.
