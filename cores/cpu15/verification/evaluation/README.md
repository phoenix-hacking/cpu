# CPU15 architectural evaluation

This campaign executes `cpu15_policy_core` with an independent SystemVerilog
architectural model and a real coherent-memory model. The core exposes predictor table and confidence parameters through its actual
backend and predictor. Prior source-bound evidence must be renewed if those
production sources change. It compares four
mechanism configurations on identical program and memory images: baseline,
value prediction, runahead, and both. Configuration pins stay constant within
an execution; the fetched program writes the same retired software policy CSR
in every variant.

The combined variant enables both mechanisms under the production admission
contract. That contract excludes runahead while a live value-prediction cohort
exists; the experiment does not invent support for simultaneous overlapping
prediction and runahead epochs.

The accepted results, when present, are in [RESULTS.md](RESULTS.md),
[measurements.json](measurements.json), and the source-bound `evidence.json` /
`evidence-run.zip`. Absence or failed validation of those receipts means the
campaign is not accepted. A source description alone is not an execution result.
[ANALYSIS.md](ANALYSIS.md) compares the two-seed averages across all seven
parameter points and records its input measurement hash.

## Programs and memory service

| Program | Dataflow | Intended control |
|---|---|---|
| Dependent pointer | Repeated root-pointer load followed by a truly dependent load and accumulator | Prediction can supply a pointer before its true result. Runahead must suppress the poisoned dependent address. |
| Independent misses | Slow root load and eight independent fixed-address loads | Exploration can discover addresses independent of the trigger. |
| Streaming | Slow root load and eight independent sequential words; the stream base advances between calls | Observe fills, cache replacement, traffic and finite-budget effects. |
| Compute | Integer additions/XORs and a final output store, with no data reads | Neither memory-speculation mechanism should activate. |

Each memory program has six calls to the same load PC. Real architectural
stores invalidate its root word between calls. The first five root values are
equal; the final value changes. Thus training, confidence and a true wrong-value
event can occur in actual instruction execution. The retirement checker, not
the predictor's own status, checks architectural outcomes. Repeated stores and
the long root latency are deliberate synthetic conditions and are part of the
reported workload, not a claim about a typical application.

Every accepted physical root-word read receives the same additional 600-cycle
hold in all four variants. The existing coherent provider also applies its
bounded seed-dependent request/response timing. The hold is measured from that
request's acceptance; it is never released by a DUT correctness event. The
ordinary data path and exploration share the actual production adapter and
cache. No cache hit or prediction result is supplied by the testbench.

## Parameter product

The fixed architectural configuration is four-wide with 16 ROB entries,
48 integer and 48 FP physical registers, eight cache words, and two runahead
exploration slots. The baseline uses a 16-entry last-value predictor, confidence
threshold 2, runahead admission age 128, and a 64-pseudo-instruction budget.

The manifest declares seven one-factor points: baseline, predictor table 4,
confidence thresholds 1 and 3, admission age 64, exploration slots 1, and
pseudo-instruction budget 8. Each point uses both native seeds 1 and 42, four
programs and four mechanism variants. These are actual elaborated RTL
parameters. This is a finite sweep, not a claim about every legal combination
or the six-wide implementation's performance.

## Independent checks and measurement definitions

Every retired instruction is executed by the independent policy-aware SV ISA
model. Complete retirement records must also match the baseline variant
exactly. Physical stores are authorized against the next independent
architectural store before being accepted; a coherent write needs that
authorization. Checkpoints must equal independent retired integer/FP state,
and the restored image must equal the saved checkpoint. No architectural
retirement or visible store may occur during the runahead barrier.

Prediction measurements use accepted full dynamic owners. They distinguish
admission, actual operand capture, actual-value validation, mismatch and replay.
Lead time is first captured predicted operand to its real validation; correct
lead time excludes incorrect predictions. This observable interval does not
by itself establish an IPC or critical-path benefit.

Each accepted prefetch fill is tracked until the end of the program. A useful
fill is observed as the resident source of an accepted normal demand hit.
This is a cache-traffic definition: a speculative normal load can count before
its eventual architectural retirement. It does not assert that every such hit
shortened a committed instruction's critical path. Other fills are late if an ordinary physical read to that same word was
already outstanding when they arrived; remaining fills are useless within the
measurement window. Normal refill, eviction and architectural invalidation
remove prior prefetch residency. The three terminal classes partition accepted
fills exactly. Rejected fills are counted separately.

Prefetch eviction counts actual valid different-word victims. A separate
demand-only direct-mapped shadow cache records a **replacement-only pollution
proxy**: real demand misses for words retained by that shadow. It uses immediate
replacement over the observed demand sequence and is not a timing simulation
or a causal count of extra application misses. Four independent architectural
executions provide the actual cycle comparison.

The interface activity proxy is Hamming distance in external request and
response payloads plus their four valid/ready controls at clock boundaries. It excludes internal nodes, clock-tree
activity, implementation capacitances and voltage. It is not a power or energy
measurement. Normal issue/completion counts and runahead pseudo instructions
are reported separately. Physical data-response latency includes ordinary and
exploratory data reads and is not architectural load latency. Retired-load ROB
residence is measured from accepted allocation of the surviving dynamic
instruction through retirement; canceled attempts remain accounted by total
cycles and replay counters, not by that residence interval.

## Exact negative

The negative changes one compiled production tracker input from the real load
value to the predicted value. This removes actual value checking at that
boundary while retaining the independent monitor's actual result observation.
The monitor requires a real mismatch to cause replay within 16 cycles and must
fail with `CPU15_EVAL_VALUE_REPLAY`. A build failure, timeout, unrelated assertion
or arbitrary nonzero return does not satisfy this negative.

This is a bounded replay-progress negative. A separate retirement barrier still
prevents the corrupted tracker state from retiring. The observed result is not
an architectural mismatch or a retirement/visibility-checker failure; the
broader original V012 obligation for that specific negative remains open.

## Reproduce

From the repository root:

```sh
sh tools/bootstrap-cpu14.sh
python3 cores/cpu15/verification/evaluation/run.py run --jobs 1 --prune
python3 cores/cpu15/verification/evaluation/run.py validate
python3 cores/cpu15/verification/evaluation/test_validator.py
python3 cores/cpu15/verification/evaluation/analyze.py
```

`--config baseline` executes one configuration for development and deliberately
does not publish a complete campaign certificate. `--prune` removes reproducible
compiler intermediates after a configuration runs. The compiler works under
a workspace-specific directory in `/tmp`; completed executables and receipts
are copied into the repository build directory. The recorded compiler argv
contains that real temporary path; validation normalizes the workspace-specific
paths for a fresh checkout. Pruning retains the native executable, build logs, execution logs, complete traces and receipts.

The archive validator rehashes current compilation sources, validates the
declared parameter/seed/variant product, rechecks archived architectural traces,
recomputes measurements from execution logs, and verifies the exact production
mutation. It does not rerun simulation when invoked with `validate`.

This campaign contributes finite evaluation evidence to CPU15-V012. It does
not grant CPU15 graduation or replace inherited software, remaining recovery
and identity obligations, formal closure, or physical-design measurements.
