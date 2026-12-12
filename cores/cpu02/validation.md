# CPU2 validation record

> This record describes the earlier implementation. See [independent builds and verification](../../docs/standalone.md) for the current source sets and reruns.

## Current standalone verification refresh — 2026-12-10

The current standalone suite passes all four canonical configurations with
**552 scenarios per run**, **2,208 scenario executions** and **50,096 complete
retirement comparisons**. The counts are repeated executions of the declared
scenarios under different seed/timing settings, not that many independently
designed scenarios.

| Configuration | Scenarios | Compared retirements |
|---|---:|---:|
| Seed 1, default delays | 552 | 12,519 |
| Seed 42, default delays | 552 | 12,529 |
| Seed 1, no background stalls | 552 | 12,519 |
| Seed 20261205, maximum random delay 31 | 552 | 12,529 |

The additional 480 dependency cases cross ten register ALU operations, four
producer/consumer distances, both source ports, three destination aliases and
two older-memory schedules. Each case requires one observed execute transfer
and one retirement accepted by the independent ISA model. Delayed-memory cells
require an actual MEM stall. The observed forwarding source is retained in the
[500-cell interaction record](verification/evidence/interactions.json), alongside
the twenty reset antecedent/restart epochs. All 500 finite cells are validated
in each of the four canonical runs.

Each of the ten reset phases now checks all 31 GPRs before reset and again after
restart, exposing zero values before overwriting them and then writing distinct
nonzero values. Across four configurations this produces **80 checked epochs,
2,480 zero-value reads and 2,480 dirty writes**. A separate actual-RTL mutation
that preserves x31 across reset compiled successfully and failed exactly at
`restart_after_reset_phase_0`: the observed x31 value was 31 and the independent
reference expected zero. The [mutation record](verification/evidence/reset-mutation.json)
retains its passing unmodified baseline, executable hash, isolated source,
commands and exact checker failure. Production RTL was not changed.

The [interaction extractor](verification/report-interactions.py) rejects missing
or duplicated cells, incomplete execution/retirement witnesses and incomplete
reset GPR masks; all fifteen acceptance tests pass. These measured products are
recorded as partial evidence in V001 and V012. Arbitrary producer-stage/stall
combinations, the full reset-coincidence product and formal graduation remain
separate requirements.

## Earlier development baseline

CPU2 implements a five-stage, in-order RV32I pipeline while preserving CPU1's architectural retirement and terminal execution-environment contract. This page records measured execution, the checks supporting it, and the remaining qualification gates. The [machine-readable results](verification/evidence/summary.json) identify source hashes, tool versions, test names, seeds, counts and log hashes. [RTL mutation evidence](verification/evidence/rtl-mutations.json) records deliberately broken isolated implementations and their checker failures.

The checked implementation and tests are SystemVerilog. Python and shell orchestrate builds and record evidence; they do not implement the CPU or its architectural oracle. Read the [interface contract](verification/contract.md), [lesson](README.md), and [test mapping](verification/tests.md) alongside this record.

## Reproduction and toolchain

The measured baseline is Verilator 5.054, official Accellera UVM 2020.3.2 and Z3 4.15.4. RTL lint and the standalone bench use `-Wall`; UVM uses the documented library warning policy with a separate strict RTL pass. Assertions, timing and tracing are compiled in; UVM also enables coverage. The generated C++ build uses two compiler jobs and bounded compilation groups at `-O0`.

```sh
make bootstrap
make regress CPU=2
make coverage CPU=2
make report CPU=2
```

`make regress CPU=2` runs four standalone configurations, the UVM scenarios at seeds 1 and 42, two specific expected-failure UVM checker tests, two actual RTL mutation experiments, and curriculum checks. `make regress-all` also runs CPU1, CPU3 and CPU4. CPU5–28 requests fail explicitly because those cores are not implemented.

CPU2 logs and reports are under `build/cpu02/results/`; successful coverage databases are under `build/cpu02/coverage/`. RTL mutation build/run logs are under `build/cpu02/mutations/`. The [CI workflow](../../.github/workflows/verify.yml) runs CPU1 and CPU2 as separate matrix jobs and preserves logs and coverage artifacts. A workflow definition does not establish that a particular remote run passed; inspect the run associated with its commit.

The build rules snapshot their inputs and validate that they remain unchanged before recording the executable's SHA-256. Every accepted run binds that build to its runner scripts, command, log and coverage hashes. Reporting and coverage merging reject stale or mixed identities. A successful process exit alone cannot pass the standalone or UVM runners: each requires its complete checked-work summary. Checked-in development evidence may name the preceding Git revision with an uncommitted-tree flag; its source hashes identify the exact tested code, while each fresh CI report names the published commit.

## Standalone SystemVerilog results

| Configuration | Tests | Compared retirement events | Base operations | Illegal encodings |
|---|---:|---:|---:|---:|
| Seed 1, bounded random memory delays | 72 | 6,952 | 40/40 | 13 |
| Seed 42, bounded random memory delays | 72 | 6,962 | 40/40 | 13 |
| Seed 1, no background random stalls | 72 | 6,952 | 40/40 | 13 |
| Seed 20261205, maximum random delay 31 | 72 | 6,962 | 40/40 | 13 |

These four configurations compare **27,828 retirement events** across 288 scenario executions. They execute the same 72 named or parameterized tests under different timing and seeds, rather than constituting 288 independently designed scenarios. `+NO_STALLS` disables background random delay; directed holds remain active so recovery and interlock checks cannot disappear.

Every configuration exercises CPU02-V001–V012, both source positions at dependency distances 1–4, actual simultaneous matching MEM/WB producers, load interlocks, independently stalled ports, stale-fetch disposal, and ten reset phases. All five stage positions are observed, with at least three occupied simultaneously. Event counts are retained in the evidence JSON, rather than inferred from the program's intended stimulus.

The suite explicitly checks an easy-to-miss case: EX waits behind an unrelated memory access while WB supplies a needed operand and then drains. EX must retain that value until it can advance. The observed capture counter is nonzero in every configuration. A same-edge instruction response/new-request counter establishes that credit turnover is actually exercised.

The metamorphic test saves one instruction image and runs that exact image under two timing schedules. It compares every DUT retirement record and total count between the runs, in addition to comparing each against the independent interpreter. Depending on the program seed, 852–857 events are compared per saved trace. No throughput or physical-frequency improvement is inferred from these correctness runs.

## UVM execution and checking boundaries

The CPU2 UVM environment is a real class-based environment using sequences, a sequencer, an active memory driver, two passive channel monitors, a retirement/pipeline monitor, analysis ports, scoreboards, covergroups, factory overrides, phase objections and watchdogs. Its tests are smoke, random, hazard, redirect, fault, reset and latency campaigns, plus a checker-negative campaign.

Each positive test passed at **seeds 1 and 42** with zero UVM errors and zero UVM fatals:

| Test | Completed programs per seed | Compared events per seed | Main purpose |
|---|---:|---:|---|
| `cpu02_smoke_test` | 2 | 58 | Architectural and two-port integration |
| `cpu02_random_test` | 32 | 3,200 | Seeded mixed instructions, operands and memory timing |
| `cpu02_hazard_test` | 16 | 264 | Full-rate fetch, actual forwarding, load interlocks and dependent control |
| `cpu02_redirect_test` | 8 | 64 | Held/accepted old fetches, delayed wrong-path responses and errors |
| `cpu02_fault_test` | 20 | 84 | Precise illegal, alignment and access faults with younger work |
| `cpu02_reset_test` | 12 | 366 | Four observed reset trigger classes and joint cancellation |
| `cpu02_latency_test` | 4 | 116 | Extended independent request and response waits |

The fourteen positive runs complete **188 programs** and compare **8,304 retirement events**. Reset runs count successfully checked retirements before cancellation as well as after restart; each has 24 reference epochs for 12 completed programs. Only the two documented no-DPI library warning IDs are allowed. Randomization failure, watchdog expiration, incomplete work, unexpected warnings, unchecked memory effects or a mismatch fails the campaign.

Hazard tests require nonzero MEM- and WB-forwarded values consumed on actual EX transfers, a real load-use interlock, redirects and pipeline overlap. Reports distinguish forwarding-selector activity, consumed forwarding and WB capture during an EX stall. The standalone suite supplies the explicit held-WB-operand scenario, ten-phase reset matrix, all twelve requirement IDs and paired-image metamorphic test; the UVM random campaign is not itself that paired-image experiment.

The architectural oracle is the unchanged `cpu01_ref_pkg::cpu01_reference`. It independently decodes instructions and implements their effects without calling the DUT decoder, ALU or pipeline logic. Reuse between standalone and UVM tests is valuable, but the two benches do not constitute two independently authored ISA models.

For the bounded deterministic test images, the scoreboard computes an architectural execution before releasing the DUT. This produces an ordered list of permitted data accesses and expected retirements. A passive monitor checks each data request **at acceptance**, before a write can alter endpoint memory. A later response must match that accepted operation, including address, direction, error, strobes and data. This arrangement allows an in-order MEM operation to precede its own WB retirement without permitting a wrong-path store or a younger operation after a fault.

The endpoint, reference and immutable expected instruction image have independent storage. Every completed program also compares the endpoint's final byte memory with the reference. Fetches may be speculative: extra instruction requests are allowed, their data/error policy is checked independently, and their count is never equated with retirement count. The tests keep writable data separate from instructions; they do not test instruction-cache coherence or self-modifying-code synchronization.

The passive instruction monitor allocates a new identity for each accepted fetch. The scoreboard records that request's address and later response independently of the DUT's debug state. Every IF-to-ID admission must match a completed owner's identity, PC and instruction; an error response admits instruction zero under the contract. The dynamic instruction ledger also marks admitted younger identities killed by redirects, records discarded fetch ownership, and requires retired identities to be known, un-killed and strictly ordered. Architectural results are checked independently of those debug signals. Stage observations provide timing and identity evidence, not the ISA oracle.

The two channel monitors account for accepted, responded and reset-canceled transactions. An old response is processed before a replacement request on the same edge. Completion requires both fabrics drained; the terminal trap may retire before `halted_o` becomes true while killed instruction reads finish. Joint reset cancels both core and memory endpoints, as required by the actual bus contract.

Assertions check blocked request/response payload stability, aligned bus addresses, read strobes, retained ID/EX/MEM identity, redirect killing IF/ID, x0 suppression, trap trace effects and quiescent halt. Stage hold assertions permit EX operands and MEM response state to update legitimately. A mirrored `store_authorized` debug flag is not used as an independent correctness check; the accepted-request scoreboard supplies that evidence.

## Coverage result

The fourteen positive UVM databases exercise **69 of 70 defined covergroup bins**. The unhit bin is `retire_cg.operation.auipc`: AUIPC is checked in the standalone 40-operation corpus but is not generated by the current UVM programs. This remains an explicit UVM coverage gap. No bin is removed or waived to present a 100% result.

These seventy bins describe the implemented UVM covergroups, not all functional crosses in the graduation plan. The separate standalone mechanism counters enforce the specific hazards, phases and timing experiments described above. The merged database also contains library, testbench, model and RTL code coverage; an aggregate percentage over all those files is not a DUT coverage score. Review annotated RTL separately. Neither code-coverage nor full functional-cross closure is claimed.

## Deliberate checker failures

The standalone `+MUTATE_TRACE` run flips the first observed destination bit and fails at `Architectural retirement mismatch`. The UVM mutation similarly changes the first observed write through a factory override and must produce exactly the `CPU02_DIFF` fatal. A second UVM negative test changes an observed fetch address between two identical instruction words. An instruction-data-only check cannot distinguish them; the independent ownership check must reject the mismatched request/admission PC with `CPU02_FETCH_OWNER`. The runner checks the UVM report, because UVM's default `$finish` action may return process status zero after a fatal. Failed and mutated runs are excluded from the positive coverage merge.

Two experiments also change actual RTL in isolated copies:

| Mutation | Required distinguishing behavior | Measured outcome |
|---|---|---|
| Older WB incorrectly defeats a matching younger MEM producer | The consumer must use the youngest available older value | Successfully compiled; architectural retirement mismatch in `immediates_shift_amounts` |
| IF/ID flush incorrectly requires ID readiness | A stall must not preserve killed wrong-path work | Successfully compiled; architectural retirement mismatch in `branch_jump_call_return_loop` |

The campaign first compiles and passes the unmodified core. Both mutant builds pass strict compilation and then fail at their intended independent checker. Compiler failures, missing tools, watchdogs and vacuous coverage are not accepted as mutation detections. Production source hashes are checked before and after and remain unchanged. The script records **2/2 detected RTL mutations**, rather than treating a checker-only corruption as proof that an RTL defect was caught.

## Requirement traceability and remaining gates

| Requirement | Current executable evidence | Remaining qualification |
|---|---|---|
| CPU02-V001–V002 | Distances 1–4, both sources, two-writer matches, WB retention, real forwarding-priority mutant | Every ALU/alias/stall cross and reduced arbitrary-value formal proof |
| CPU02-V003–V004 | Load consumers in arithmetic/control/address/store data; independent store address/data forwarding and byte memory | Full consumer/latency/lane/fault cross closure |
| CPU02-V005–V006 | Killed register/store/illegal/fetch-error work; older delayed-load fault versus younger branch/store/illegal instruction | Exhaustive reachable age and simultaneous-event bins |
| CPU02-V007–V008 | Dual backpressure, held and accepted old fetches, delayed errors, replacement request turnover, actual kill/stall mutant | Formal ownership/priority proof and reviewed unreachable-cross accounting |
| CPU02-V009–V010 | Mixed memory/FENCE/control work, port overlap, stage holds, branch operands and new JALR target sources | Full resource/operand/control coverage closure |
| CPU02-V011 | Exact saved-image equivalence across two timing schedules, independent retirement and byte-memory checking | Wider generated programs and a separately recorded throughput/ablation study |
| CPU02-V012 | Ten observed reset phases plus UVM reset campaigns and explicit canceled transactions | Full reachable phase/response/redirect coincidence cross; core-only surviving-fabric reset requires a new interface contract |

All twelve scenario families have executable evidence. This does not close every planned functional cross, prove unbounded progress, or establish a formal result. The suite index retains `verification_closure: not_claimed`.

The blocking in-order MEM stage prevents younger data operations from passing an unresolved older access. Consequently, some speculative data-response races described for later CPUs are unreachable here. Wrong-path instruction responses are reachable and explicitly checked. Environment fairness is required for eventual request acceptance, response completion and terminal drain.

## Scope of the milestone

CPU2 preserves the 40-operation RV32I teaching execution environment: no privileged CSR/interrupt implementation, caches, MMU, M/C/F/D/V extensions, SMP or OS boot. The common normative ISA pin remains the manifest's 20250508 release; attachment dates do not silently change it.

The [PDF audit](../../docs/source-pdf-update.md) checked all 21 newly attached exports, comprising 666 pages, against the previously read source bodies. The canonical CPU2 architecture and verification rows and revised recovery report do not require a different CPU2 architecture. Clipped wide PDF tables are documented, with complete recovered report text retained as the source for truncated content.

No ISA certification, complete functional/code coverage, formal proof, four-state X-propagation analysis, CDC/RDC result, synthesis timing/PPA, FPGA result or silicon result is claimed. Those require separate evidence. Later-stage implementation and qualification status is maintained in each CPU’s own folder.
