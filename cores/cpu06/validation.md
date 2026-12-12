# CPU6 executed verification

> This record describes the earlier implementation. See [independent builds and verification](../../docs/standalone.md) for the current source sets and reruns.

This record is generated from source-bound executable, log and coverage manifests. A changed input, missing campaign, unexpected fatal or empty checker invalidates it. The source hashes identify the measured files; the base revision is not a claim that an uncommitted snapshot was already published.

**Result:** 19 declared runs accepted; UVM ordinary covergroup bins **57/57**. These are explicit environment goals, not a percentage of processor correctness. Formal, ISA-certification and physical implementation closure are not claimed.

## Executed campaigns

| Run | Result | Observed checks and work |
|---|---|---|
| `fast-seed-1` | pass | programs=1, events=375, hart0=194, hart1=181, checks=2942961, memory_events=97, coherence_events=331, atomics=32, interventions=17, invalidations=18, interrupts=1, user_ecalls=3, sfences=2, ifences=2, ptw_requests=50, external_requests=156, cycles=5408 |
| `fast-seed-42` | pass | programs=1, events=375, hart0=194, hart1=181, checks=2952209, memory_events=97, coherence_events=331, atomics=32, interventions=17, invalidations=18, interrupts=1, user_ecalls=3, sfences=2, ifences=2, ptw_requests=50, external_requests=156, cycles=5425 |
| `fast-no-stalls` | pass | programs=1, events=375, hart0=194, hart1=181, checks=2579025, memory_events=97, coherence_events=331, atomics=32, interventions=17, invalidations=18, interrupts=1, user_ecalls=3, sfences=2, ifences=2, ptw_requests=50, external_requests=156, cycles=4739 |
| `fast-long-delay` | pass | programs=1, events=375, hart0=194, hart1=181, checks=4050545, memory_events=97, coherence_events=331, atomics=32, interventions=17, invalidations=18, interrupts=1, user_ecalls=3, sfences=2, ifences=2, ptw_requests=50, external_requests=156, cycles=7444 |
| `unit-seed-1-delay-7` | pass | checks=36620, transactions=244, reads=79, writes=158, lr=5, sc_success=2, sc_failure=3, interventions=127, invalidations=123, errors=5, memory_transactions=120, litmus=25, amo32=511, amo64=511 |
| `unit-seed-42-delay-31` | pass | checks=43656, transactions=244, reads=79, writes=158, lr=5, sc_success=2, sc_failure=3, interventions=127, invalidations=123, errors=5, memory_transactions=120, litmus=25, amo32=511, amo64=511 |
| `unit-seed-257-delay-0` | pass | checks=31701, transactions=244, reads=79, writes=158, lr=5, sc_success=2, sc_failure=3, interventions=127, invalidations=123, errors=5, memory_transactions=120, litmus=25, amo32=511, amo64=511 |
| `cpu06_smoke_test-seed-1` | pass | completed_cases=1, epochs=1, compared_events=329, coherence_transactions=284, architectural_programs=1, checks=2708953, reset_aborts=0 |
| `cpu06_smoke_test-seed-42` | pass | completed_cases=1, epochs=1, compared_events=331, coherence_transactions=285, architectural_programs=1, checks=2690467, reset_aborts=0 |
| `cpu06_coherence_test-seed-1` | pass | completed_cases=1, epochs=1, compared_events=0, coherence_transactions=49, architectural_programs=0, checks=804842, reset_aborts=0 |
| `cpu06_coherence_test-seed-42` | pass | completed_cases=1, epochs=1, compared_events=0, coherence_transactions=49, architectural_programs=0, checks=809738, reset_aborts=0 |
| `cpu06_atomic_test-seed-1` | pass | completed_cases=1, epochs=1, compared_events=0, coherence_transactions=115, architectural_programs=0, checks=1558596, reset_aborts=0 |
| `cpu06_atomic_test-seed-42` | pass | completed_cases=1, epochs=1, compared_events=0, coherence_transactions=115, architectural_programs=0, checks=1560772, reset_aborts=0 |
| `cpu06_latency_test-seed-1` | pass | completed_cases=2, epochs=2, compared_events=636, coherence_transactions=545, architectural_programs=2, checks=7173779, reset_aborts=0 |
| `cpu06_latency_test-seed-42` | pass | completed_cases=2, epochs=2, compared_events=636, coherence_transactions=545, architectural_programs=2, checks=7367987, reset_aborts=0 |
| `cpu06_reset_test-seed-1` | pass | completed_cases=1, epochs=2, compared_events=305, coherence_transactions=260, architectural_programs=1, checks=2471058, reset_aborts=1 |
| `cpu06_reset_test-seed-42` | pass | completed_cases=1, epochs=2, compared_events=307, coherence_transactions=261, architectural_programs=1, checks=2484668, reset_aborts=1 |
| `cpu06_dirty_data_mutation_test-seed-1` | expected failure | expected_fatal=CPU06_DIRTY_VALUE, fatal_records=1 |
| `cpu06_permission_mutation_test-seed-1` | expected failure | expected_fatal=CPU06_PERMISSION, fatal_records=2 |

## Functional coverage

Ordinary bins: 57/57. Ignored bins: 1; illegal bins: 0 (zero hits required). Only positive UVM runs contribute.

All currently defined ordinary bins were hit. Unspecified crosses and the broader graduation obligations remain open.

## Scope and remaining obligations

- The two harts reuse CPU5 RV64IMAFDC/Sv39 execution and have private physically addressed unified MSI L1s backed by a shared non-inclusive L2. The fabric deliberately serializes coherence transactions.
- The implemented global memory order is sequentially consistent, a stronger permitted behavior than RVWMO. The bounded named litmus checks do not constitute an exhaustive weak-memory execution-graph checker.
- The executed two-hart software uses M/S/U privilege, shared atomics, user mappings and acknowledged MSIP/remote SFENCE.VMA/FENCE.I. An SMP Linux boot is a separate open graduation milestone.
- DMA is restricted to the documented uncached window. Abrupt unquiesced hart reset, an arbitrary coherent DMA master and directory/network scaling are outside this implementation; controlled quiesce-before-hart-reset is explicitly specified.
- Progress checks assume responsive memory, eventual response acceptance and released snoop pauses. Formal liveness, full protocol coverage and physical implementation closure are not claimed.

## Reproduce

```sh
make regress CPU=6
make coverage CPU=6
make report CPU=6
```

See [implementation contract](verification/contract.md), [executable mapping](verification/tests.md), [machine-readable evidence](verification/evidence/summary.json) and the [stage graduation plan](verification.md).
