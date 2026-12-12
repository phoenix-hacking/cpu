# CPU15 current status

> The [standalone core](cores/cpu15/standalone.md) and its [current validation](cores/cpu15/standalone-validation.md) supersede the build instructions below. The following historical results remain specific to their original revisions.

CPU15 implements scoped value prediction and architectural runahead on the CPU14-derived four- and six-wide cores. **All twelve current finite campaign families are accepted; the complete CPU15 curriculum stage remains open.**

This page supplements the preserved historical READMEs and original requirement register. Those files are inputs to earlier certificates and remain at their certified versions. Their historical `planned` labels do not describe the implementation summarized here.

## New policy-core implementation and qualification

The implementation target is `cpu15_policy_core`. Its predictor capacity and confidence threshold now propagate through the real backend to the production predictor. Default behavior remains a 16-entry last-value table with a two-bit counter and threshold two. The new experiments elaborate actual hardware parameters.

| New campaign | Current result | Scope |
|---|---|---|
| Integrated confidence and capacity | Nine configurations, 18 healthy executions, 5,868 independently checked retirements, 936 actual loads and 936 stores, and one exact production-counter fault detected | Capacities 1/4/16 crossed with thresholds 1/2/3; independent committed-history and ISA oracles check cold reset, confidence 0/1/2/3, saturation, wrong-value replay, full-PC replacement, domains, enable transitions and real dependent operand use. [Confidence guide](cores/cpu15/verification/confidence/README.md). |
| Architectural UVM and inherited policy-core products | Sixteen healthy executions, 404 case executions, 80,989 checked retirements including reset/restart prefixes, and two exact negatives. The four UVM runs check 1,528 retirements and all 24 declared bins each; ordinary inherited runs cover 144 cells, with 152 separate reset/quiesce cases | Native Accellera UVM with a sequencer, driver, passive monitor, independent ISA/store/policy scoreboard and coverage subscriber. The declared product also includes the ordinary and reset/quiesce inherited matrices at both widths, plus six-wide consumer-timing and coherence-probe matrices. [UVM guide](cores/cpu15/verification/policy-uvm/README.md). |
| Policy recovery and repeated ownership | Four healthy executions and one exact RTL negative; 974 checked retirements, 20 warm resets, 24 genuine stale responses, 1,197 accepted transport owners checked, six exact local tuple reuses under changed epochs | Six actual runahead reset profiles plus matching/wrong-value predictions across three warm epochs. Complete 4,096-bit architectural checkpoint checks; actual producer-bound branch recovery; coherent-memory preservation; stale responses from one and two earlier epochs. Both seeds close all 34 runahead and 26 active-reset bins with zero illegal hits. [Recovery guide](cores/cpu15/verification/policy-recovery/README.md). |
| Architectural workload and parameter evaluation | Seven parameter points, two seeds, four programs and four mechanism variants: 224 cells, 30,912 independently checked retirements and 23,184 exact trace comparisons; one actual missing-validation fault detected | Baseline, VP, runahead and both execute identical program/memory images. Measurements include prediction admission/accuracy/lead, replay, fills, work, traffic, a replacement pollution proxy and interface activity. [Results](cores/cpu15/verification/evaluation/RESULTS.md) and [parameter analysis](cores/cpu15/verification/evaluation/ANALYSIS.md). |

The confidence fault changes a saturating production counter into a wrapping counter. The recovery fault makes the real policy CSR retain domain label 17 across warm reset. Each must fail at its specific independent checker; an arbitrary simulator error does not count as a successful negative. The evaluation fault is precisely a missing-replay-progress failure, because another production barrier still prevents invalid retirement. It is not described as an architectural retirement or store-visibility failure.

The UVM/inherited campaign separately detects a copied-retirement observation fault with its independent UVM scoreboard and a compiled production fault that writes the policy CSR before retirement. Its validator rejects 23 semantic evidence corruptions. The recovery validator passes 17 checks, including rejection of 13 adversarial evidence corruptions. The evaluation validator rejects seven semantic corruptions and has passed relocation into a source-only checkout. Confidence has strict positive/negative parser controls. Native covergroups, independently checked event counters, architectural traces, and bounded proofs remain separate evidence types. Their totals are not a CPU coverage percentage.

The [ordinary trigger-return matrix](cores/cpu15/verification/policy-trigger/README.md)
also passes on the actual policy core at widths four and six. Across two
seeds per width, all 64 cases pass with 3,904 architectural records and all
62 ordinary native bins hit per run, with zero illegal hits. Its scope is
ordinary trigger return; the remaining combined recovery products stay open.

The [timer/trigger overlap campaign](cores/cpu15/verification/policy-trigger-irq/README.md)
additionally qualifies a timer IRQ raised on the same edge as the genuine
trigger response in all four controller states. Four runs on actual
policy RTL check 16 cases and 1,120 architectural events across both
widths. Each timer interrupt is taken at the precise restart PC after
restoration. This evidence is distinct from Linux and the still-open
broader recovery coincidences.

The [same-cycle replay/branch check](cores/cpu15/verification/policy-age-priority/README.md)
passed six cases on six-wide and [six additional cases on four-wide](cores/cpu15/verification/policy-age-priority/width-four/README.md) actual policy cores. A younger
dependent branch and older load replay competed on the same edge; the
older inclusive replay won in every case. This does not qualify selective
replay or other event coincidences.

The [minimum-tag board check](cores/cpu15/verification/linux/platform/epoch/min-epoch/README.md)
passed 32 two-hart coherent rounds with one tag per hart and 2,089
provider-certified reuse barriers. This verifies the smallest allocation
limit on the qualified board. The [warm-reset delta](cores/cpu15/verification/linux/platform/epoch/warm-epoch/README.md) verifies one coincident reset/reuse and coherent restart, not arbitrary provider behavior.

The [timer request and replay coincidence](cores/cpu15/verification/policy-irq-replay/README.md)
adds two six-wide and [two four-wide cases](cores/cpu15/verification/policy-irq-replay/width-four/README.md). A timer request on the conflicting recovery edge
was taken at the precise restarted load two cycles later, and MRET and
the new physical load passed the architectural checker.

The [opt-in six-wide selective reissue experiment](cores/cpu15/verification/selective-plan/live-execute/README.md)
reacquired corrected operands and reissued only the two dependent instructions
without refetching the head or reissuing the checked independent operations.
Both seeds passed 272 total reference retirement checks across the same narrow
settled integer profile. The canonical recovery path is unchanged; mixed
windows and integration still require qualification. A [four-wide delta](cores/cpu15/verification/selective-plan/execution-deltas/README.md)
passed two additional runs and 272 retirement checks in the same narrow profile.

## Preserved and renewed evidence

The first seven campaigns below retain their exact earlier CPU15/component source scopes. The final policy campaign has been freshly rerun and republished against the parameterized production RTL. Evidence for an older top is not automatically promoted into coverage of the new policy core.

| Campaign | Accepted finite result |
|---|---|
| Integrated warm reset | Two seeds, six profiles each; 588 architectural retirements, 48 coherent stores, 12 rejected stale duplicates, 34 ordinary bins per seed, exact restore-corruption negative. [Guide](cores/cpu15/validation-recovery.md). |
| Trigger return states | Widths four and six, two seeds and 16 programs per execution; 3,904 retirements, 3,660 exact comparisons, 62 ordinary bins per execution, exact checkpoint-restore negative. [Guide](cores/cpu15/verification/trigger-completion/README.md). |
| Prediction consumers | Two seeds, 48 programs and 16 correct/wrong × consumer × validation-order cells; 1,398 retirements, 932 comparisons, 32 predictions and 240 independently authorized stores. [Guide](cores/cpu15/verification/prediction-completion/README.md). |
| Explorer poison and bytes | Two seeds, 15,324 product cells per seed, independent dependency/byte-history oracle, all declared ordinary bins hit, six real RTL faults detected. This is an engine campaign. [Guide](cores/cpu15/verification/explorer-completion/README.md). |
| Architectural controls | Two seeds, seven enabled/disabled boundaries, 896 retirements, 448 comparisons, 24 ordinary bins per seed, actual missing-flush negative. [Guide](cores/cpu15/verification/control-completion/README.md). |
| Adapter pressure | One/two/four exploration slots, two seeds, 36 parameterized cells and 72 observations, 12 ordinary bins per execution, actual starvation negative, full-owner histories under explicit bounded providers. [Guide](cores/cpu15/verification/adapter-pressure/README.md). |
| Bounded actual-adapter safety | Thirteen independent and ten production assertions, eight reached covers, safety bound 12 states, exact canceled-fill negative at bound 10. This is not unbounded liveness or arbitrary external fairness. [Guide](cores/cpu15/verification/formal-adapter/README.md). |
| Retired policy and domains | Four healthy executions, 1,142 checked retirements, 250 exact comparisons, 36 ordinary bins and five illegal defaults at zero, two exact production faults, strict lint at widths four and six. Thirty parser and 23 archive-corruption controls pass. [Guide](cores/cpu15/verification/policy-completion/README.md). |

The prior [wave-one](cores/cpu15/verification/wave1-testplan.md), [wave-two](cores/cpu15/verification/wave2/README.md) and [wave-three](cores/cpu15/verification/wave3/README.md) evidence remains preserved and revalidated. The curriculum metadata/link gate passes for all 28 CPUs and 349 named scenarios; that gate checks curriculum structure and links, not execution of every scenario.

## What the measurements show

The following values are means of the two published seeds at the default parameter point. Every accepted physical root-word read has the same deliberate additional 600-cycle service hold. These are synthetic mechanism programs, not application benchmarks.

| Program | Baseline cycles | VP cycles | Runahead cycles | Both cycles |
|---|---:|---:|---:|---:|
| Dependent pointer | 5,612.0 | 6,448.0 | 6,065.5 | 6,707.5 |
| Independent misses | 8,297.5 | 9,032.5 | 7,994.5 | 8,709.5 |
| Streaming | 8,383.0 | 9,113.0 | 7,982.0 | 8,697.5 |
| Compute control | 2,820.0 | 2,820.0 | 2,820.0 | 2,820.0 |

Runahead alone reduces cycles by approximately **3.65%** on independent misses and **4.78%** on streaming. It adds approximately **8.08%** on the dependent-pointer program. Value prediction and combined mode are slower on all three memory programs. Correct value predictions and earlier operands do not by themselves establish a performance benefit.

Across all parameter points, 1,632 accepted exploratory fills divide into 1,344 useful and 288 useless fills under the documented cache-traffic definition. Late fills, fill evictions, replacement-pollution misses and rejected fills are all zero. These are measured absences; this campaign does not qualify forced nonzero cases in those categories. Useful demand hits can include speculative normal loads. Interface bit transitions are an activity proxy, not watts or joules. See the [complete analysis and definitions](cores/cpu15/verification/evaluation/ANALYSIS.md).

## Software control and supported boundaries

Machine-private CSR `0x7c0` controls value prediction and runahead with bits zero and one; CSR `0x7c1` holds a twelve-bit domain label. Legal fetched CSR operations take effect at retirement. U/S accesses are denied, the effective data privilege participates in the domain, and external enable pins remain stable configuration caps. The [policy RTL guide](cores/cpu15/rtl/policy_integrated/README.md) defines the interface.

Value prediction is admitted for a plain integer ROB-head load. Runahead requires an eligible unresolved ROB-head plain integer load, an accepted physical trigger request, machine mode with bare translation, no MPRV or active PMP configuration, hart zero, centralized operands, no pending admission stop, and no live value-prediction cohort. The active ENTRY-through-RESTORE barrier excludes a live ordinary prediction; a delayed physical trigger response can outlive restoration and needs its own coincidence qualification.

The adapter has one ordinary slot shared by the trigger and normal demand, plus separate exploration slots. Bounded queued-demand progress does not imply two simultaneously live ordinary requests or a service guarantee for an unspecified provider. The [integration boundaries](cores/cpu15/verification/current/integration-boundaries.md) distinguish actual runtime evidence, source-level reachability arguments, bounded proof assumptions and remaining obligations.

## Verified progress and remaining work

**Inherited compatibility is complete within its released inventory:** the
2,451 required CPU14 outcome identities and 16 additional width outcomes
are accounted for, including 195 valid unchanged archives. This count is
not a completion percentage for CPU15.

The [CPU15 board tests](cores/cpu15/verification/linux/platform/README.md)
now verify hardware machine timers and architectural UART interrupts on the
actual pair of CPU15 cores, in the centralized compatibility profile with
value prediction and runahead disabled. The separate [CPU5 reference
board](cores/cpu15/verification/linux/reference/README.md) reaches real
Linux supervisor execution and its interrupt-controller and console
drivers. It has not yet reached userspace. None of these scopes establishes
CPU15 Linux SMP boot or CPU15 graduation.

The original requirement register retains **13 broad open rows**, comprising twelve scenario products and the graduation gate. The [maintained remaining-work ledger](cores/cpu15/verification/current/remaining.json) records progress and unresolved work for every original ID. Passing a finite subset does not silently close its entire parent requirement.

The remaining work is now concrete:

1. **Keep the inherited evidence at its accepted scope.** The
   [qualification inventory](cores/cpu15/verification/current/inherited/README.md)
   binds the original 2,419 CPU14 outcomes plus 32 adapter controls across
   35 tiers and 16 additional width outcomes. The qualified compatibility
   profile does not execute the complete speculation and recovery product.
2. **Finish CPU15 Linux/VM bring-up.** The compact OpenSBI board now starts the second
   CPU15 hart in supervisor mode, and the [early Linux handoff](cores/cpu15/verification/linux/platform/linux-smp/README.md) confirms pinned Linux code retiring in supervisor mode on the boot hart. Verify that Linux enables translation
   and reaches userspace on both harts,
   and the cumulative assessment cases pass at their stated scope. The
   original [verification plan](cores/cpu15/verification.md) remains binding;
   CPU5 reference boot and bare-metal CPU15 interrupts are prerequisites,
   not substitute results.
3. **Close the remaining recovery and identity products.** These include reachable same-edge branch/value/trap/interrupt/trigger coincidences, composition of the now-qualified ordinary trigger-return matrix with other recovery states, minimum-width exhaustion, epoch/counter lifetime and provider-certified transport recycling. Six observed local tuple reuses are finite witnesses, not an unbounded lifetime proof.
4. **Complete ordering, training, and service composition.** Resolve older-store/fence causes against ROB-head-only prediction admission; establish the required integrated squash/training-rejection controls; compose supported core/adapter/provider bounds and the remaining configuration products. Source exclusion arguments and bounded simulation are not exhaustive proofs.
5. **Finish the original evaluation negatives and applicable event classes.** The new missing-validation fault detects bounded replay failure while a separate retirement barrier remains effective. The original specific retirement/visibility-failure negative and forced late/pollution/rejection products remain open. Physical timing, area and power are unmeasured.

CPU16 is outside this work. Full CPU15 graduation still requires the remaining independently reproducible evidence and a reviewed final source/requirements audit.

## Reproduce and review

Run from the repository root:

```sh
# Revalidate the source-bound current campaigns and the obligation inventory.
make -f cores/cpu15/current.mk validate

# Check the deterministic inherited inventory without executing RTL.
make -f cores/cpu15/current.mk inventory

# Install pinned tools, then execute every current native and proof campaign.
make -f cores/cpu15/current.mk bootstrap
make -f cores/cpu15/current.mk verify JOBS=1

# Individual additions.
make -f cores/cpu15/current.mk confidence JOBS=1
make -f cores/cpu15/current.mk policy-uvm JOBS=1
make -f cores/cpu15/current.mk policy-recovery JOBS=1
make -f cores/cpu15/current.mk evaluation JOBS=1

# Deliberately returns nonzero while full-stage obligations remain open.
make -f cores/cpu15/current.mk graduation
```

The [current index](cores/cpu15/verification/current/evidence.json) binds each campaign's actual certificate and archive. The [current guide](cores/cpu15/verification/current/README.md) describes how source bytes, native commands, binaries, raw logs, exact negative identities and coverage artifacts are validated.

The [updated CI workflow](.github/workflows/cpu15-current.yml) is configured to execute eleven native jobs and a separate bounded proof, remove old receipts before execution, require all twelve fresh artifacts, and validate the assembled index and curriculum links. Its triggers include the imported core directories and tool sources. This describes the reviewed workflow configuration; it does not claim that the updated workflow has already run successfully on GitHub.
