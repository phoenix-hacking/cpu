# CPU15 verification plan

**Status: standalone component verification is implemented. All thirteen original CPU15 requirements remain open.** The complete stage still requires the integrated CPU14-derived core and runahead machinery. The normative environment, scenario products, proof obligations and graduation requirements below are unchanged.

## Current standalone evidence scope

The [wave-one environment](verification/wave1-testplan.md) instantiates the production value predictor and prediction tracker in a real Accellera UVM test. A passive pre-edge monitor feeds separate SystemVerilog models: a committed-value history for the predictor and an age-ordered queue for the tracker. Neither model reads internal DUT state or derives its expected result from DUT ready signals. Directed boundaries and deterministic seeded events cover prediction confidence and policy, complete identities, actual/order validation, store barriers, oldest commit, replay selection and cancellation.

The runner uses three finite parameter profiles and seeds 1 and 42. It records actual output comparisons, accepted component events and native covergroup counters. The actual RTL mutation checks remove update-on-squash protection, order validation and complete-owner matching; each must fail its specific independent checker. Accepted results are recorded only in the current source-bound `verification/evidence/wave1.json` and its `verification/evidence/wave1-run.zip`, including the separate bounded-formal receipts. If either output is absent or `make -C cores/cpu15 validate` rejects it, qualification is incomplete. This source description does not claim a passing campaign, coverage closure or proof.

The emitted `transactions` metric is `allocations + commits + predictor_updates`. These are component-interface events, including distinct commit and predictor-training observations, not ISA execution or retirement counts. A tracker store permission result is an additional speculation barrier, not the complete coherent memory visibility decision. Tracker restart metadata does not demonstrate that a real rename checkpoint was restored.

Stage closure still requires integration with CPU14, real prediction ancestry and consumers, the LSQ/coherence ordering oracle, actual store visibility, runahead entry/explore/drain/restore, poison and temporary stores, resource-progress obligations, inherited suites, architectural traces and all four mechanism ablations. The [requirements register](verification/requirements.json) keeps every original requirement open and labels first-wave sources as partial evidence only.

## Environment and observation

Extend the CPU14 core environment with a programmable latency memory agent, predictor observation monitor, runahead-mode monitor, and a shadow committed-state checkpoint model. The architectural scoreboard consumes only true retirement; it rejects pseudo-retirement on that interface.

The predictor model calculates confidence from a separate history of validated load outcomes. A speculative-dependency tracker records prediction ancestry without consulting DUT ready bits. Memory visibility is observed at the coherent commit boundary, not merely at store-queue enqueue.

Use [UVM](../../docs/uvm.md) virtual sequences to coordinate independent agents. Passive monitors publish accepted requests, responses, cancellations, architectural events, and errors through analysis ports. Scoreboards identify operations by the full domain/hart/epoch/transaction tuple applicable to this stage, not response arrival order. Reset changes the epoch and resolves outstanding work under the specified reset contract. Protocol monitors check stability under backpressure and exactly one terminal outcome per accepted transaction.

## Stage scenarios

| ID | Requirement and stimulus | Independent checker / assertion or formal obligation | Functional coverage and closure evidence |
|---|---|---|---|
| CPU15-V001 | Force a constant-load prediction to change from 7 to 9 after its consumers execute, including a dependent store. | Sequential SV ISA model checks retired registers; memory scoreboard rejects any store derived from the invalid prediction. | Cross correct/wrong prediction × dependent ALU/branch/address/store × validation before/after consumer completion. |
| CPU15-V002 | Drive confidence through reset, training, saturation, mismatch, replacement, and domain switch. | Independent saturating-counter model compares lookup eligibility and updates only on permitted validated events. | Every confidence boundary and table hit/miss/alias/replacement bin; mutate update-on-squash to require failure. |
| CPU15-V003 | Return a value equal to prediction while an older store or coherence probe creates an ordering violation. | LSQ ordering oracle requires replay despite value equality; no retirement until both value and order validate. | Cross value equal/unequal × store violation/probe/fence × replay reason. |
| CPU15-V004 | Enter runahead with a ROB-head miss; complete the trigger in each controller state. | Shadow checkpoint equality after restore; pseudo-retirement cannot advance architectural instruction count. | Entry/explore/drain/restore crossed with trigger return and finite response backpressure. |
| CPU15-V005 | Build chained poisoned address, branch, and arithmetic consumers plus independent loads. | Independent dependency graph checks poison propagation and absence of requests from invalid addresses. | Depth 1/2/many × consumer kind × independent request present/absent; mutate one poison edge. |
| CPU15-V006 | Execute runahead stores followed by same-address and partial-overlap exploratory loads. | Byte-wise temporary-store model checks communication; architectural memory remains unchanged by runahead stores. | All byte enables and overlap classes × valid/poisoned store data × eviction of temporary entry. |
| CPU15-V007 | Fill exploration MSHRs and hold responses while the trigger and a demand request need service. | Reservation invariant and bounded-service property under a stated fair memory assumption. | Empty/near-full/full budgets × demand/trigger/exploration arbitration; cover demand progress at maximum exploration pressure. |
| CPU15-V008 | Overlap a branch recovery, failed value prediction, trap, interrupt, and trigger return. | Age-priority recovery model selects the precise restart; every canceled identity becomes ineligible to retire. | Pairwise event coincidences plus one all-events case at oldest/younger positions. |
| CPU15-V009 | Reuse predictor, ROB, and physical-register indices after squash and epoch rollover. | Full-identity scoreboard discards late results; prove no live or unvalidated instance aliases a reused tag. | Minimum-width counters wrap with old response outstanding; epoch exhaustion invokes specified drain/flush. |
| CPU15-V010 | Switch trust domains after training and request prediction disable through privileged control. | Policy model checks no forbidden cross-domain hit/training; control takes effect at its documented boundary. | Same PC across domains × tag collision × enabled/disabled × speculative access classification. |
| CPU15-V011 | Assert reset during prediction validation, pseudo-retirement, or checkpoint restoration. | Reset epoch invalidates pending completions; reset memory contract distinguishes committed from exploratory stores. | Every controller state × reset with/without outstanding memory × delayed pre-reset response. |
| CPU15-V012 | Run four mechanism ablations with identical workloads and inject a missing validation gate. | Golden architectural traces agree across all correct variants; mutation must trigger a specific retirement/visibility checker. | Track useful/late/useless fills, prediction coverage/accuracy, replay count, and every scenario ID exercised. |

## Closure and evidence

Close all prediction ancestry and runahead state/event crosses. The architectural memory scoreboard must observe zero runahead store visibility. Require a bounded recovery/progress argument with explicit memory fairness assumptions; report energy and speed as measurements only after execution exists.

Every row needs a linked executable sequence/property, deterministic replay seed, observed checker result, and achieved functional bins before promotion. Crosses must include reachable corner combinations rather than only individual coverpoints. Unreachable bins need a reviewed configuration or formal justification. Code coverage supplements these requirements and cannot replace them. Inject the listed checker mutations and demonstrate that the expected monitor or scoreboard fails; an always-green test is insufficient.

Run the supported SystemVerilog/UVM subset on the pinned Verilator toolchain in [the common verification guide](../../docs/verification.md). Formal obligations and CDC/RDC analysis require separate evidence when Verilator cannot establish them; label such results pending. Finish with the [assessment gates](../../docs/assessment.md), cumulative Linux/VM workloads appropriate to this stage, and [source/version records](../../docs/sources.md).
