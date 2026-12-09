# CPU15 wave-one reduced component formal campaign

This campaign checks the actual `cpu15_value_predictor` and
`cpu15_value_tracker` production RTL. It contributes bounded component evidence
to CPU15's first implementation wave. It does not execute a CPU, prove a rename
checkpoint, integrate speculative operands, implement runahead, or close the
original CPU15 stage requirements.

## Cases and checked boundaries

| Case | Reduced configuration | Required result |
| --- | --- | --- |
| Predictor | Two entries; four-bit PC/value; two-bit domain/confidence; threshold two | Four public-output invariants in all sixteen modeled states and six reached cover goals. |
| Tracker | Two entries; four-bit owner/PC/value; three-bit age; two-bit domain | Six public-event/ghost-state invariants in all twelve modeled states and six reached cover goals. |
| Squashed-training control | Predictor with its one squash guard removed in an isolated source copy | The specific stateful `formal_lookup_hit` assertion must fail with a concrete counterexample within four states. This is a required negative control, not a safety pass. |

The predictor's separate history accepts only committed, real-value-valid,
order-valid, nonsquashed observations. Its two-entry placement uses a direct
parity expression, independently of the RTL folding helper. It checks every
lookup's hit, eligibility, confidence and supplied value after arbitrary training,
replacement, flush, disable and reset events. Covers require actual eligibility,
saturation, retained prediction after squashed training, suppression of a trained
entry under disable/domain flush, and another domain's training during a flush.

The tracker model is keyed by abstract owner labels, not DUT storage slots. It
records only public allocation, completion, order, commit and cancellation
events. It checks population and acceptance, oldest validated retirement,
same-edge failure and allocation store barriers, exact actual-value training,
conservative replay selection and held-payload stability. Covers require an
actual commit, equal-value ordering replay, held replay, a late canceled-owner
response with replacement work live, allocation/store exclusion and order
revocation coincident with a commit request.

The clocked experiment begins with reset; subsequent reset, flush, readiness,
data, tags, orders and requests are symbolic. The tracker caller allocates fresh
four-bit labels 1–15 and stops at exhaustion. Labels do not reset or wrap when
the tracker clears. This implements the documented complete-owner nonreuse
premise and permits arbitrary old or unallocated response labels. It proves no
architectural tuple packing, cross-hart recovery, epoch reuse, external drain
barrier or unbounded liveness result. Ages can vary and wrap between empty
cohorts; an occupied cohort rejects nonincreasing ages through the actual RTL.
The twelve-state tracker bound covers the declared finite reduced-component
scenarios; it is not an unbounded or full-core correctness claim. An exploratory
sixteen-state tracker run exhausted its 300-second command budget before all
states completed. Its raw diagnostic is retained separately in
`build/cpu15/formal-wave1-diagnostic-tracker16`; it earns no safety, coverage or
graduation credit and is not part of the accepted archive.

## Tools, raw evidence and acceptance

Bootstrap uses the unchanged, hash-pinned CPU14 formal dependency manifest:

```sh
sh cores/cpu14/verification/formal/bootstrap.sh
python3 cores/cpu15/verification/formal-wave1/run.py run
python3 cores/cpu15/verification/formal-wave1/run.py validate
```

Yosys `read_slang` elaborates the actual source, maps memories and asynchronous
reset, and emits a finite bit-vector transition model. Pinned SMTBMC with Z3
checks safety and cover reachability; no assume-guarantee facts, transformed
state encodings, or reduced production equations are introduced. The reduced
configuration and public-environment contract are the finite boundary. The
negative source copy is reconstructed from its unique guarded replacement.

Every accepted case retains exact source hashes, tool-file identities, command
arguments, exit results, complete bound-check logs, emitted models, raw solver
queries and concrete VCD witnesses. The archive has an exact inventory and
per-member hashes. A timeout, solver error, unsupported result, unreached cover,
missing witness, stale source or unrelated negative assertion does not pass.
Safety and cover counts remain separate from the one expected-failure control.

Archive-only `validate` does not rerun proofs or require installed solvers. It
recomputes current source identities and the exact case/command/property/log/
witness inventory from the preserved execution bytes, checking every positive
safety step and exact named cover. It decodes every concrete VCD's ordered SMT
steps, initial reset and clocked goal history; each logged cover must exercise
its specific goal bit. The negative witness must contain accepted squashed
training followed by the exact public lookup/history mismatch. It can validate
relocated artifacts:

```sh
python3 cores/cpu15/verification/formal-wave1/run.py validate \
  --certificate /path/to/evidence.json --archive /path/to/evidence-run.zip \
  --source-root /path/to/checkout
```

The Python entry point is `validate(certificate_path=None, archive_path=None,
source_root=None)` and returns the recomputed summary. The wave-one aggregate
uses that same validator. Only an accepted `evidence.json` plus its matching raw
archive records executed results; this document alone supplies no proof credit.
