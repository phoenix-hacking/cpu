# CPU15 source correspondence for archived evidence reuse

The user requested that completed tests be reused from their archives. The
additive policy implementation preserves the qualified original files and
derives five new modules through a small, reviewed set of explicit source
transformations. This report states the correspondence that supports reusing
unchanged/default-profile evidence and the limits requiring new tests.

```sh
python3 tools/cpu15-source-correspondence.py
python3 tools/cpu15-source-correspondence.py --check
```

The script compares complete file bytes using **29 explicit transformations**;
it rejects a missing, duplicate or undeclared transformation. Each original
file's SHA256 must match the source map in the accepted wave-three certificate.
The generated
[`source-correspondence.json`](../cores/cpu15/verification/closure/source-correspondence.json)
binds both sides, the transformation identities, the policy-wrapper premises and
the script itself. The normal archive validator separately validates the
predecessor evidence chain. Neither command reruns a processor test.

## Exact source changes

| Original module | Additive derivative | Reviewed change |
|---|---|---|
| `cpu11_service` | `cpu15_closure_service` | Add policy ports and connect a transparent standard-CSR wrapper; service queues, serialization, translation and transaction ownership remain source-identical. |
| `cpu15_runahead_backend` | `cpu15_closure_backend` | Add predictor parameters with the existing defaults, carry the policy domain into owner records, and instantiate the domain-aware prediction control. Renaming, scheduling, completion, recovery and retirement equations are unchanged. |
| `cpu15_prediction_control` | `cpu15_closure_prediction_control` | Replace hardcoded predictor geometry/domain with parameters and a domain input; retain the existing default geometry. Full owner scope asserts the current domain. All validation, recovery, retry and retirement gates are unchanged. |
| `cpu15_runahead_core` | `cpu15_closure_core` | Connect policy state and observations, gate value/runahead enables, flush on committed policy changes, and select the new wrappers and adapter. All other wiring and state are source-identical. |
| `cpu15_runahead_adapter` | `cpu15_closure_adapter` | Encode normal-service generations as the complement of their token; require exploratory generation equal to token and the correct hart. The FIFO/ledger admission, selection, response, cancellation and capacity logic is unchanged. |

The new `cpu15_policy_csr` wraps the unchanged `cpu11_csr`. It is additional
logic and needs new verification. Its exact current bytes and the guards used
in the following argument are recorded separately; it is not represented as a
previously verified module.

## Default-policy state relation

For the relevant archived profile, take identical inherited parameters and
inputs, the normal reset contract, predictor entries 16 and threshold 2, and no
executed access to the new custom CSR range `0x7c0`–`0x7cd`. Compare architectural
retirement and accepted service behavior, projecting away the new policy/debug
outputs and applying the owner relabeling below.

The policy wrapper initializes its new state to domain zero and control `3`.
The only subsequent state update is guarded by `policy_change_o`, which requires
a committed, permitted machine-mode write to a custom control CSR and no
coincident trap. Under the no-custom-access premise that guard is false. Thus
an induction over clock edges preserves domain zero, both enables set, and no
policy-change pulse.

For a standard CSR access, `custom_address` is false. The wrapper passes the
original read/write/commit operands and all inherited interrupt, trap, return,
retirement and floating-point inputs directly to the same `cpu11_csr` module.
Its standard CSR result and legality selection return the inherited outputs.
The new state neither stores nor reinterprets standard CSR state.

Substituting the constant policy state into the new core gives:

* `external_value_enable && control[0] && !runahead_barrier` equals the original
  `external_value_enable && !runahead_barrier`.
* `external_runahead_enable && control[1]` equals the original runahead enable.
* The added runahead-cancel term `!control[1]` is false.
* The added table-flush term `policy_change` is false.
* Prediction-owner domains and committed training domains are zero.
* Predictor geometry remains 16 entries and threshold 2.

The complete textual transformation check shows that no additional backend,
service or prediction-control state changes are hidden behind that
specialization. This is a source and state-correspondence argument; it is not
a solver-produced proof over the complete core transition system.

The premise excludes custom CSR reads as well as writes. A custom read can
intentionally produce different architectural behavior from the old core even
when it does not change policy state. New CSR/domain/disable behavior must use
the new policy tests, not this default-profile argument.

## Owner encoding correspondence

The earlier adapter separated normal-service owners from exploratory owners
using the restricted exploratory domain. Software-programmable domains make
that restriction inappropriate. The new adapter preserves every identity field
except the normal-service generation:

\[
F_C:(\mathrm{token}=t,\mathrm{generation}=t)
\longmapsto(\mathrm{token}=t,\mathrm{generation}=\sim t).
\]

Exploratory owners retain their original encoding and satisfy
`generation == token`. For 64-bit Boolean vectors, no value equals its own
bitwise complement. Equality between a normal and an exploratory owner would
therefore require the impossible condition `t == ~t` once their token fields
are equal. The classes are disjoint even when the software domain is `0xffff`.

Within the normal class, equality is preserved because the token and every
other identity field are retained, and complementation is a bijection. Within
the exploratory class the mapping is the identity. Consequently the same-class
matches and stale-owner rejections are preserved under the relabeling. This
argument assumes legitimate, fully specified Boolean owner values and the
unchanged lifetime/nonreuse contract.

The adapter's remaining scheduling, payload, queue and ledger equations are
byte-identical under the reviewed transformation. The class encoding does not
itself create a proof of allocator freshness, counter rollover, arbitrary reset
histories or downstream memory progress. Those claims retain their original
scope. New nonzero-domain runahead tests observe the changed integration and
complete owner lifetimes directly.

## What may be reused and what needs new evidence

Source-identical leaves retain their source-bound archived results. Archived
default-policy programs satisfying the stated premises have the documented
specialization and owner relation above, rather than an unexplained claim that
all new RTL is identical. Reused results still belong to their original
configurations, finite workloads and proof bounds.

New tests remain necessary for privileged control access, committed domain
switches, disabling either mechanism, counter visibility, nonzero-domain
runahead, and the interactions changed by those paths. Previously missing
consumer-timing and reset-state scenarios are also new work. Neither an old
passing archive nor an exact source delta supplies those observations.

The correspondence record reports `new_processor_executions: 0` and
`whole_core_formal_equivalence: false`. It provides an inspectable reason to
reuse relevant archived evidence without overstating the proof or repeating
completed unchanged tests.
