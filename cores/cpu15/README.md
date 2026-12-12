# CPU15 — Value prediction + runahead

**The standalone core implements Waves 1 and 2. Wave 3 verification is in progress.**

Start with the [build guide](standalone.md), the [standalone results](standalone-validation.md)
and the [Wave 3 evidence](verification/final/README.md). The [requirement register](verification/requirements.json)
tracks the original scenario products. From the repository root, run
`make report CPU=15` to validate saved results or `make wave3 CPU=15` to run the extended tests.
The production [source list](rtl.f) selects the integrated core and its local dependencies.

## Earlier milestones

The first wave introduced a PC and domain tagged last-value predictor,
a tracker for outstanding predictions and an Accellera UVM component environment.
The second connected prediction ancestry, validation, recovery and runahead to
the rename, execution, load/store, coherent memory and retirement paths.
The [wave plan](wave-plan.md) describes the original acceptance contract.
Historical component archives apply to the revisions that produced them.

## Why this machine exists

CPU14 can search a wider instruction window, yet a missing value still stops its consumers and a long miss at the ROB head eventually exhausts capacity. CPU15 explores two different responses. Value prediction supplies a guessed operand to dependent work while the real producer executes. Runahead checkpoints architectural state and explores future instructions solely to discover useful memory accesses. Neither mechanism changes the RISC-V ISA or relaxes precise retirement, RVWMO, privilege checks, or the coherent Linux platform inherited from earlier stages.

Read the project report **Value Prediction and Runahead/Pre-execution** alongside [Mutlu et al., HPCA 2003](https://doi.org/10.1109/HPCA.2003.1183532) and [efficient runahead, ISCA 2005](https://people.inf.ethz.ch/omutlu/pub/mutlu_isca05.pdf). The historical pressure was memory latency outgrowing affordable associative windows. These papers establish designs and evaluations; their reported gains are not predictions for this core.

## Follow one speculative value

Consider `ld x5,0(x10); add x6,x5,x7; sd x6,0(x11)`. A trained predictor supplies 7 for `x5`, while the real load eventually returns 9. Rename allocates the usual physical destination plus prediction identity. A separate predicted-ready condition permits the add to execute; actual completion is still required for validation. The store may calculate address and data, but cannot become visible while its older load remains unvalidated.

When 9 arrives, the comparator rejects the prediction. First implement a conservative squash of the load and its younger instructions, restore the saved rename/checkpoint state, then re-execute with prediction suppressed for that instance. Increment the epoch so a late result computed from 7 cannot write a recycled physical destination. Only later attempt selective dependent replay: it must find every transitive consumer, including addresses and control decisions, and preserve unrelated work without losing dependencies.

Equality alone is insufficient. A correctly guessed load can still violate memory ordering after a coherence event or an older store resolves. Validation therefore requires both the real value and legal ordering under the inherited LSQ/coherence machinery. Train only from validated observations under a documented domain policy; speculative outcomes must not accidentally raise confidence.

## Follow one runahead epoch

A cache miss reaches the ROB head and passes an age/usefulness admission test. Save the committed map and required restart state, mark the unavailable result invalid, and enter runahead. A younger load with a valid independent address can fetch a useful line. A load whose address depends on the missing value propagates poison and issues no fabricated address. Pseudo-retirement releases exploration resources; it produces no architectural retirement event.

Runahead stores communicate through a temporary structure with byte-valid metadata if later exploratory loads need their values. They never update architectural memory. When the trigger returns, cancel exploration, restore the checkpoint, and restart normal execution. Account separately for useful fills, late fills, pollution, and instructions that will execute again. The [AVD study](https://people.inf.ethz.ch/omutlu/pub/mutlu_micro05.pdf) supplies an optional extension: predict only pointer-producing values that unlock another miss. This is a different confidence/cost problem from permitting predicted values to support eventual architectural retirement.

## Incremental SystemVerilog construction

Implement `value_pred` and `value_conf` first with a PC/domain-tagged last-value table and saturating confidence. Add `value_verify` and `replay_ctrl`, carrying prediction identity through execution and retirement. Make predictor absence or low confidence fall back to ordinary execution. Then add `runahead_ctrl`, `runahead_ckpt`, and `poison_map`; implement entry, explore, drain/cancel, restore, and normal states before any advanced filtering. Define what happens if a trap, interrupt, reset, or trigger completion arrives in each state. Reserve demand MSHRs so exploration cannot prevent the original miss from completing.

Architectural rollback does not remove cache timing effects. Provide a domain-tag/flush policy and a privileged disable control. [FLOP](https://www.usenix.org/conference/usenixsecurity25/presentation/kim-jason) is primary evidence that value speculation requires a security analysis. Partitioning predictor entries alone is not a proof of whole-core noninterference.

## Experiment and exit gate

Compare four builds: baseline, value prediction, runahead, and both. Sweep confidence, predictor capacity, admission age, and exploration request budget on dependent pointer chains, independent misses, streaming accesses, and compute-only controls. Report prediction coverage and accuracy separately, useful lead time, replay cycles, extra executed instructions, demand latency, traffic, and toggle-based energy estimates. High accuracy with no critical-path benefit is a valid negative result.

Graduate only after wrong predictions, overlapping epochs, coincident recovery events, and coherence-order violations preserve the sequential architectural trace. Explain exactly why each retained speculative side effect is permitted, and demonstrate that disabling either mechanism recovers the prior functional baseline.

## Evidence and assessment

Use the [source inventory](../../docs/sources.md) to distinguish normative specifications, research proposals, vendor disclosures, and measured inference. Complete the [stage verification plan](verification.md), [cumulative verification contract](../../docs/verification.md), [UVM workflow](../../docs/uvm.md), and [assessment gates](../../docs/assessment.md). Historical comparisons are mechanisms to study; this remains a RISC-V implementation.
