# CPU15 implementation waves

CPU15 adds value prediction and runahead to the completed CPU14 baseline.
The original twelve verification scenarios and graduation requirement remain
the stage contract. Wave completion is an implementation milestone; every
original full-stage requirement stays open until integrated evidence satisfies
its complete interaction product.

## Wave one — prediction and validation foundations

Implement a last-value predictor with complete PC/domain tags, bounded confidence,
committed-only training, replacement and explicit flush/disable semantics.
Implement a separate outstanding-prediction tracker with complete owner identity,
real-value and ordering validation, a conservative store barrier, commit-only
training, and a backpressured replay request. Preserve the qualified CPU14 sources,
archives and metadata.

The executable milestone uses real production SystemVerilog, independent UVM
reference models, observed native covergroup counters, actual RTL mutations and
reduced bounded formal harnesses. Three parameter profiles and two seeds exercise
the foundations. It does not execute RISC-V programs on a CPU15 core, feed
predicted data into the CPU14 operand fabric, restore a rename checkpoint, or
perform runahead.

## Wave two — integrate actual speculative execution

Carry prediction identity and dependency ancestry through the actual CPU14
rename, collectors, execution, completion, LSQ and retirement paths. Preserve
actual-value completion separately from predicted availability. Connect the
tracker's gates to the real architectural and coherent visibility boundaries.
Capture and restore genuine rename/restart state, and suppress the failed
prediction for the re-executed instance.

Then implement the runahead entry/explore/drain/restore controller, committed
checkpoint, poison propagation, temporary byte-valid store communication and
reserved demand/trigger memory capacity. Exercise actual dependent consumers,
branches, addresses and stores. Establish the physical full-owner lifetime,
epoch-exhaustion, domain-transition, reset and provider contracts.

## Wave three — close the original integrated stage

Execute every original CPU15-V001–V012 product and CPU15-G001 against the
integrated core. Re-establish applicable inherited CPU01–CPU14 behavior on
changed paths. Run baseline, value-prediction, runahead and combined ablations
with identical workloads and independent architectural/coherent-memory oracles.
Complete the original coincident-recovery, ordering, poisoned-access, temporary
store, demand-progress, domain and reset domains, with exact checker negatives
and explicit formal/fair-service limits.

Publish source-bound raw execution and coverage evidence, measured performance
and traffic, all requirement certificates and the final graduation result.
No percentage of total implementation effort is inferred from the number of
completed waves.
