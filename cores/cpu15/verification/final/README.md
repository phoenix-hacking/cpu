# CPU15 Wave 3 verification

This archive checked ten scenarios before the guarded release.
The [release extension](../../../../verification/cpu15-16-completion/README.md)
supplies the remaining V008, V009 and G001 evidence. The limitations below
describe the original archive. See the [original scenarios](../../verification.md),
[current ledger](../requirements.json) and [machine-readable results](coverage.json).

## Reproduce the results

From the repository root, use the pinned Verilator 5.054 and Z3 4.15.4
toolchain. The archive checks need only Python 3.12.

| Command | Action |
|---|---|
| `make report CPU=15` | Recheck the standalone, transport, ablation, timer and Wave 3 evidence |
| `make wave3-check CPU=15` | Recompute Wave 3 results, try 11 corruptions and audit checked requirements |
| `make wave3 CPU=15 JOBS=2` | Build all profiles, run both seeds, run checker controls and solver queries, then regenerate the archive |
| `python3 cores/cpu15/verification/final/run.py build reset_matrix-w4 reset_matrix-w6` | Rebuild just the two reset profiles with Verilator on PATH |
| `make graduation CPU=15` | Recheck archived and release evidence together |

[run.py](run.py) enumerates the profiles and constructs their ordered source
lists. The prefix of [core.f](core.f) matches [rtl.f](../../rtl.f) exactly.
The three additional RTL files model the coherent platform. All SystemVerilog
inputs are in CPU15. The reference packages, tests and monitors use the
existing standalone design. No production RTL changed in this campaign.

The [compressed archive](observations.json.xz) contains a JSON map from
relative run names to raw log, native coverage, selected retirement trace,
extracted logic, solver receipt and checker-rejection text. For example, from
the repository root, inspect one run with the following command.

```sh
python3 - <<'PY'
import json, lzma
with lzma.open('cores/cpu15/verification/final/observations.json.xz', 'rt') as stream:
    print(json.load(stream)['reset_matrix-w6/42.log'])
PY
```

## What ran

The 90 seeded executions comprise 44 builds with seeds 1 and 42, plus a
separate reset campaign on the inherited execution binary for each seed.
The priority and access tests are deterministic and counted separately.
The [audit](audit.py) checks coordinate order, measured multiplicities,
native counters, simulation completion, the intended checker failures and
the source digests. The 466 grouped keys include directed evidence for
open requirements. They are not a percentage of design coverage. Some
fixtures reuse a larger coverage package for a specialized subset. The
record gives the observed native hits and definitions for each individual
run, including runs with no covergroup.

| Requirement | Measured evidence and disposition |
|---|---|
| V001 | All 16 prediction, consumer and timing cells per width and seed. Eight disabled controls accompany the enabled cases. A bad early validation cancels the pending consumer. Each run checks 120 coherent writes. |
| V002 | Independent committed history at 1, 4 and 16 entries crossed with thresholds 1, 2 and 3 at width six, plus the width-four default. All four confidence states observed. A separate program checks that only the corrected load trains after squash. |
| V003 | Equal and unequal actual results crossed with an alias, a disjoint older store, a coherence probe and an ordinary response at the LSQ boundary. The controller chooses order replay even for a matching value. Real programs check probes and a held older store followed by FENCE. Both widths replay the changed value and accept the unchanged value. |
| V004 | Four states and two finite hold schedules per width and seed. The monitor distinguishes physical return from next-cycle notification. A RESTORE return must not revive the epoch. Four more cases raise a timer interrupt on the physical return edge. |
| V005 | Per seed, 84 dependency cases cross three depths, both source positions, seven operations and presence of an independent request. The graph and instruction models check each pseudo-operation and request. |
| V006 | Per seed, 15,232 memory coordinates cover four store widths, seven load encodings, eight offsets, 17 displacements, two poison states and two eviction choices. Eight additional boundary cases and four full-core variants check partial forwarding and coherent visibility. |
| V007 | Three adapter capacities, three pressure levels, cancellation and two service schedules give 36 cases per seed. Maximum observed demand latency was 23 cycles. The conditional bounds below apply. |
| V008 | **Open.** Priority logic, registered trigger exclusion, retained physical replies, fault, branch and timer programs cover parts of the recovery product. |
| V009 | **Open.** Minimum and full transport limits, duplicate rejection and warm reset are covered. The backend instruction-token lifetime remains conditional. |
| V010 | Four domain relationships, 16 access classes and both enable states give 128 cases. A retained tag at the same index must miss after a domain change. The architectural CSR suite hits all 26 policy bins per width and seed. |
| V011 | Ten scenarios per width and seed hit all 34 recovery bins and all eight observed state and ownership bins. Each run checks ten stale replies, timer rearm and 670 retirements. The existing active-prediction suite checks validation during reset. |
| V012 | The [ablation archive](../ablation/results.json) supplies 64 default-parameter cases and the missing validation control. Its 8,832 retirements, 280 predictions, 248 matches, 32 replays and 380 useful, zero late and 80 unused fills are reused. |
| G001 | **Open.** Each seed adds 36 inherited execution cases, 38 pause or reset cases and 224 Sv39 cases including 96 faults. The two-hart timers and earlier UVM profiles are checked independently by the report target. |

## What the tests establish

**Ordering and policy.** [access.py](access.py) takes the unchanged
eligibility and exact violation blocks from the selected LSQ and the
effective domain and enable logic from the core. The [fixture](cpu15_access_tb.sv)
drives those blocks and the actual replay controller, predictor and tracker.
An older live store beside an already predicted head is an adversarial
interface test. In an ordered ROB prefix a live older instruction precedes
the head candidate, so that pair cannot be created by normal dispatch.
The [prefix projection](../standalone/rob.py) supplies the age argument
under its no-exhaustion premise. The fetched older-store tests check the
actual head restriction. The access fixture deliberately retains the old
predictor entry to exercise full tags even when a normal domain transition
would flush it. The CSR programs separately check privileged access and
the committed control boundary.

**Recovery.** [priority.py](priority.py) extracts the actual effective
replay, redirect, durable acceptance, ROB invalidation and outer priority
logic. An independent logical-age scan checks 983,040 input combinations
across four rotating heads, 240 distinct branch and prediction ages, 16
ordering inputs and 64 control settings. This isolates combinational logic.
It does not show that upstream control can issue every request together.
The registered trigger requires active runahead, which excludes an active
prediction cohort in the reduced proof. A physical request can outlive
restore. The retained-response program observes one such case. V008 still
needs a complete accounting of reachable pairs, or formal exclusions, for
both relative ages including late physical returns.

**Ownership.** The minimum test holds the final physical request live with
1, 2 or 4 available tags. The integrated 64-tag tests exhaust the namespace
during live exploration and check warm reset, stale rejection, provider
certification and fresh reuse in that order. The [transport record](../transport/results.json)
also exercises all 65,536 physical tags and warm epoch saturation. Correct
reuse assumes that a provider certificate closes every earlier reply.
Backend dispatch tokens are a separate 64-bit namespace. The simulation
assertion detects overflow, while the ROB argument assumes no overflow.
V009 needs an enforceable lifetime bound or a proved drain and restart
before that counter can wrap.

**Progress.** [proofs.py](proofs.py) runs 14 reduced transition and
arithmetic projections with 97 unsatisfiable queries and 58 satisfiable
witnesses or controls. The runner maps legacy checker paths to byte-identical
copies of the selected sources and checks the updated guard expressions.
These are conditional models, without whole-core equivalence. If the
provider is ready within R, returns the matching response within D and
the client consumes it within Q cycles, use H = 3R + D + 5 and B = 4H + 6.
The bound from an eligible ordinary request is 3B to admission, 4B to
presentation and 4B + Q to consumption. This requires a stable translation
epoch, an initially ready walker, a free response buffer for the waiting
class and an operating interval without reset, fences, quiescence or serial
preemption.

**Checker sensitivity.** Twelve negative runs reject two lost poison
edges, an unknown temporary byte, an evicted alias, wrong sign extension,
lost trigger poison, demand starvation, wrapping confidence, premature
training on squash, an altered retirement, reversed recovery age and a
missing domain compare. [test_archive.py](test_archive.py) also rejects
eleven corruptions of the saved observations.

**Graduation.** The remaining inherited programs and cumulative Linux
checkpoint must run or be reconciled against the standalone selection.
The [earlier Linux record](../default-core-integration/linux-sv39/receipt.json)
belongs to a different simulator. The new Sv39 fixtures run real page
tables, privilege transitions, PMP and fault checks. They do not execute
a Linux kernel. No userspace boot, silicon timing or signoff claim follows
from this campaign.
