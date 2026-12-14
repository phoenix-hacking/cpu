# CPU8 completion qualification

This December 14, 2026 publication closes the three remaining original CPU8
requirements from `2caf0a7975b9a918bd75237664118eaffcb5bc40`. CPU8 has **21 checked
requirements, zero open requirements and zero inapplicable requirements**:
twelve mandatory scenarios and nine gates. Every original ID, title and
required interaction is preserved. The production SystemVerilog is unchanged.

The work combines newly executed formal queries and targeted RTL interaction
tests with revalidated, source-identical simulation archives. Completed
inherited tests and the long Linux run were reused after their exact sources,
commands, observations and negative controls were checked.

## Closed requirements

| Original requirement | Completed evidence | Review entry point |
| --- | --- | --- |
| CPU08-G007 — Stage-specific graduation and adversarial obligations | All twelve original scenarios and eight other gates; explicit adversarial clause mapping; independent store address/data timing; full completion queue and decoded FIFO with redirect; precise-fault lesson; separate scoreboard and head-blocking counters | [Graduation and assessment](../../cores/cpu08/verification/backlog7/assessment.md), [backend interactions](../../cores/cpu08/verification/backlog7/adversarial/README.md), [frontend interactions](../../cores/cpu08/verification/backlog7/frontend/README.md), [complete qualification](../../cores/cpu08/verification/backlog7/qualification.json) |
| CPU08-G008 — Reduced formal safety, nonvacuity and progress qualification | Actual-source induction, reset-reachable witnesses, exact full-width predicate partition proofs, source mutations and repairs, explicit eventual-service progress argument, exact solver-input provenance | [Accepted proof composition](../../cores/cpu08/verification/backlog7/qualified/completion-README.md), [formal results](../../cores/cpu08/verification/backlog7/qualified/results.json), [input consumption](../../cores/cpu08/verification/backlog7/proof-inputs/results.json) |
| CPU08-G009 — External firmware and OS qualification | Actual two-hart CPU8 running configured OpenSBI and Linux through userspace, checked hart affinity and shared atomic synchronization | [Boot results](../../cores/cpu08/verification/backlog7/boot/results.json), [raw console](../../cores/cpu08/verification/backlog7/boot/console.log) |

G007 is accepted only after every other original CPU8 requirement is checked.
The publication gate reconstructs each new row from its unchanged original
contract and the complete canonical qualification record. It rejects unrelated
passing evidence, missing measured cells, unfinished checked rows, an extra
closure or a changed requirement.

## What the audit added

An independent review found two concrete gaps in the earlier broad graduation
mapping. CPU8 had not run the independent store address/data readiness product
used in the later CPU9 archive. The earlier full-queue and branch-recovery
results also did not establish the required simultaneous full-queue redirect.
The new SystemVerilog supplement executes those interactions against the actual
CPU8 backend with an independent accepted-program and architectural-state
ledger. Its report identifies the enumerated geometry, timing products,
observed witnesses, checker negatives and raw run records.

Across four and default eight entries, **60 store-readiness cases and 49,920
simultaneous full-queue/redirect cases** pass. Two deliberate observer corruptions
fail at their exact intended checks before contributing any positive coverage.

The decoded-instruction FIFO is a separate full condition. Its dedicated
frontend campaign fills the real FIFO through the public fetch interface,
redirects while full, and checks recovery to the requested PC. A further
redirect while a target fetch is outstanding exercises stale-response rejection
and target instruction/epoch handling. The campaign varies output hold time,
fetch response delay and subsequent one- or two-lane consumption.
It passes **18 full-FIFO recovery cases, 18 delayed stale-fetch discards and 72
exact target-PC/payload dispatches**, with 2,699 independent checks. Two additional
observer controls verify detection of incorrect FIFO clearing and stale-response
acceptance.

The old `backlog7/README.md` belongs to the immutable formal preparation and
contains an overly broad statement that the inherited products already cover
both interactions. The new adversarial report and graduation assessment give
the corrected evidence attribution. That historical statement is not used as
behavioral evidence.

The lesson trace also makes the precise-fault contract observable. The younger
add and add-immediate complete while the older divide remains unfinished. The
divide and add then retire in order. The oldest load receives a cause-13 fault
at the checked execution boundary; the younger completed add-immediate is
discarded. The independently checked fault-visible state is **x5=12, x8=16,
x11=0 and x13=99**. All 32 integer registers are checked after each edge. This
trace illustrates backend fault ordering; inherited whole-core tests provide
the separate translation and privilege evidence.

Five concurrent-versus-serialized workload pairs retain identical retirement
traces and final state. Their assessment reports RAW wait cycles, WAW blocked
dispatch lanes, full-queue blocked lanes, incomplete-head cycles and
out-of-order completions separately. Counts with different units are not
summed. These are simulated workload costs, not physical-frequency estimates.

## Accepted formal scope

The proof instantiates the production `cpu08_backend` with two circular queue
entries, both dispatch/retirement lanes and all five execution-unit ports. The
reduction uses four architectural names in each integer/FP namespace and six
allocated lifetimes. Data, PCs, lifetime identities and comparisons retain all
64 bits; held execution requests retain all 812 bits.

The final composition retains all **54 original query obligations**. It accepts
**103 solver records**: 50 original query records and 53 exact partition and
equivalence queries. The new queries partition
captured operands into 24 exhaustive clauses and held requests into 15 clauses,
newly allocated operand capture into six clauses, and retained instruction
identity into four clauses. Four equivalence theorems connect each complete
conjunction to its original compiled predicate. Eight arithmetic proofs
justify the exact frontend expression substitutions. No failed, timed-out or
incomplete query is counted as accepted evidence.

Reset establishes the complete invariant; all 22 invariant-preservation
conjuncts and twelve consequences are required. Thirteen reset-reachable
witnesses include completion holes, oldest faults, both lanes, WAW stalls,
request/result backpressure, slot reuse and retained producer values. Three
actual-source mutations produce counterexamples, and the repaired source
passes the corresponding obligations.

Safety permits arbitrary unit and memory completion delays. Progress is stated
separately: with no further allocation, a finite rank decreases on head service,
and round-robin distance establishes eventual acceptance of retained results.
The argument assumes eventual FU-request acceptance, completion including
memory service, response retention and retirement service. The finite
six-allocation epoch ensures a last allocation. It does not claim progress
without those environmental obligations.

The original monolithic `cpu08-backlog7-proof.py check` and intermediate
`cpu08-backlog7-qualification.py check` are not the final acceptance commands.
The former required decomposition of four predicates; the latter completed 41
partition/equivalence queries but did not close its two direct predicates.
The timed-out direct attempt is retained without being counted as a pass.
Frozen tooling, models and preparation records remain derivation inputs.
Use **`cpu08-backlog7-formal-completion.py check`** and
**`cpu08-backlog7-inputs.py check`** for the accepted composition.

The input audit distinguishes the original campaign's first explicit hash
observation during execution from its final observation. New queries record
actual input bytes, archive identity and filesystem metadata immediately
before and after execution. It maps every accepted query to the exact model
it consumed and discloses the observation timing; it does not invent earlier
receipts for reused runs.

This establishes the declared reduced structural contract. Unlimited allocation
epochs, token exhaustion, arbitrary queue geometry, every ISA encoding and
physical timing/signoff are outside this proof. Those limits remain explicit
after the requirement is checked.

## External Linux qualification

| Observation | CPU8 result |
| --- | ---: |
| Simulated cycles from one cold reset | 102,500,654 |
| Contiguous checkpoint segments | 5 |
| Hart 0 user-mode retirements | 1,881 |
| Hart 1 user-mode retirements | 1,561 |
| Checked shared atomic sum | 1,024 |

The SystemVerilog board instantiates the actual two-hart CPU8 system. The C++
driver supplies only clocks, reset and simulator checkpoints. The five segments
form one continuous cold-boot execution, not separately restarted guests.
Each handoff has a checked checkpoint identity.

The pinned image uses OpenSBI 1.6 and Linux 6.12.60. The guest reaches `/init`,
pins its processes to different harts, checks their identities and verifies
the shared atomic result. Architectural observers require supervisor and user
execution with Sv39 on both harts. A malformed-DTB negative fails at its named
assertion before guest execution. The portable validator checks the retained
source/build identities, configuration, segment logs, checkpoint chain,
guest output and negative result, with 44 damaged-evidence controls.

This is qualification of the recorded minimal platform and userspace workload.
It is not a claim about every Linux configuration, peripheral or application.

## Reproduce the acceptance checks

```sh
make backlog-check
# Equivalent CPU8-specific alias:
make cpu08-completion-check

# Focused archive review:
python3 tools/cpu08-backlog7-formal-completion.py check
python3 tools/cpu08-backlog7-inputs.py check
python3 tools/cpu08-backlog7-adversarial.py check
python3 tools/cpu08-backlog7-frontend.py check
python3 tools/cpu08-backlog7-lesson.py check
python3 tools/cpu08-backlog5-metrics.py check
python3 tools/cpu08-10-backlog7-boot.py check --cpu 8
python3 tools/cpu08-backlog7-graduation.py check
make graduation CPU=8
```

The combined gate runs the required damaged-evidence controls as well as these
checks. It reconstructs the exact starting source/ledger view for the earlier
six publication batches, verifies all **14,341 baseline files**, and rechecks
all **186 earlier CPU1–10 closures**. Only the three CPU8 requirements change.
Other CPUs' canonical ledgers remain exactly as they were at the baseline.
The existing Actions archived-evidence job invokes the same gate on pushes
and pull requests.

The CPU8 `graduation` target checks the complete committed qualification and
all source-bound ledger rows. It reconstructs all **57 ordinary native UVM
bins** from raw coverage, rejects any positive illegal bin, and validates the
declared executed regression/control inventory. This replaces the target's
dependence on an untracked local build summary while retaining the full bin
and scenario requirements. The shared historical coverage-audit implementation
and its fingerprints remain unchanged.

[The publication record](results.json) binds the final source and evidence
fingerprints; [the check transcript](checks.log) records the executed commands
and their outcomes. Portable checks require Python and the repository, without
old build products. Individual campaign records retain the commands and tool
identities for fresh simulator or solver execution.

## Exact remaining requirements

| CPU group | Open IDs | Count |
| --- | --- | ---: |
| CPU1–8 | None | 0 |
| CPU9 | G007, G008, G009 | 3 |
| CPU10 | G007, G008, G009 | 3 |
| CPU11–14 | None | 0 |
| CPU15 | V008, V009, G001 | 3 |
| CPU16 | G001 | 1 |
| CPU17–27 | None | 0 |
| CPU28 | V001–V012, G001 | 13 |
| **Repository total** | | **23** |

CPU1–10 decrease from nine to **six** open requirements; **189 of the original
195** are checked. The repository decreases from 26 to **23** canonical opens.
CPU24–26 use their synchronized canonical ledgers. This publication does not
claim closure of any CPU9/10 work that exists only in separate local trees, or
resolution of unrelated qualification workflows.
