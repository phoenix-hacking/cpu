# Assessment and advancement

A stage is complete when the learner can explain, implement, verify, and evaluate its new mechanism while preserving the inherited contract. Passing a short demonstration alone is insufficient.

| Area | Weight | Evidence |
|---|---:|---|
| Mechanism and history | 20% | Explain the prior bottleneck, the invention, and a case where it loses |
| Implementation | 25% | Readable SystemVerilog, explicit ownership, synthesis/lint evidence appropriate to the stage |
| Verification | 30% | Named scenarios, independent checks, assertions, coverage holes, reset/fault interactions, reproducible failures |
| Measurement | 15% | Controlled baseline, useful counters, raw results, sensitivity to configuration |
| Teaching artifact | 10% | Annotated trace/waveform and a concise design review another learner can reproduce |

## Mandatory advancement gates

1. Write the supported ISA/platform/configuration contract before claiming compatibility.
2. Pass inherited executable suites plus the stage's implemented cases. Document adaptations when interfaces change.
3. Demonstrate a checker failure on a deliberate, reversible mutation. An unrelated crash is not a successful mutation test.
4. Explain every uncovered mandatory scenario. A coverage exclusion needs a reason and reviewer, not a blanket percentage waiver.
5. Reproduce a failure and its repair from the recorded revision, command, seed, and configuration.
6. Show that the new mechanism does useful work through a controlled experiment and that a stress case reaches its intended resource limit.

No stage earns verification closure merely from 100% line coverage. Code coverage says something executed; architectural coverage asks which semantic cases were checked; assertion coverage asks which premises and failures were exercised. A multicore stage also needs ordering/ownership evidence. A speculative stage also needs recovery/lifetime evidence.

## Suggested review questions

For CPU1: why can memory delay change cycles without changing retirement? What distinguishes a valid instruction that writes `x0` from an illegal encoding?

For CPU2–7: which instruction owns a fault when execution overlaps? Which event makes a store visible? How are variable instruction length, interrupts, TLB invalidation, and multiple retirement lanes represented?

For CPU8–15: what removes false dependencies? When can a register be reclaimed? How is the youngest older matching store selected? What survives a redirect? Can a value be correct while its memory ordering is wrong?

For CPU16–23: how does a masked vector fault restart? Which state is per hart? Which resource dependency could create deadlock? Which memory outcomes are allowed, rather than merely observed? What is the worst refresh/QoS interaction?

For CPU24–28: what permits migration? What is the retry scope of a link error? What is the containment boundary of a hardware fault? Which benchmark supports each specialization, and what is its opportunity cost?

## Research-stage submission

Submit a hypothesis, baseline, workload provenance, configuration/seed manifest, mechanism ablations, distributions rather than only averages, and negative results. Distinguish simulation assumptions from implementable hardware. A project that demonstrates a clear limit honestly is stronger than an unexplained speedup against a poorly matched baseline.
