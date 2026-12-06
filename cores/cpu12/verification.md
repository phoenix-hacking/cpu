# CPU12 verification plan

**Status:** integrated RTL and independent unit campaigns are implemented; executed closure is tracked per requirement in [requirements.json](verification/requirements.json). An open requirement is not a completed verification claim. [Lesson](README.md). Inherit [CPU11](../cpu11/verification.md), retaining the complete memory/coherence/privilege contract while widening and decoupling instruction supply.

## Environment

Use [SV/UVM](../../docs/uvm.md) virtual sequences to control predictor outcomes, instruction/data memory timing, translations, redirects, and queue backpressure independently. Add FTQ generation/lifetime, predictor-history, RAS, and prefetch monitors. An independent SV fetch-path model determines architectural byte order; a separate predictor model checks learning/recovery but is never trusted as the architectural PC oracle. Follow [verification policy](../../docs/verification.md).

| ID | Stimulus and required behavior | Checker / assertion or formal obligation | Coverage |
|---|---|---|---|
| CPU12-V001 | Fill/drain/wrap FTQ while prediction, prefetch scanning, demand consumption, and retirement advance at different rates. | Ownership ledger prevents overwrite until all required metadata consumers finish; no omitted/duplicated region. | Occupancy × each cursor relation × wrap × backpressure source. |
| CPU12-V002 | Fetch four mixed 16-/32-bit instructions across lines with zero, one, or several branches. | Independent aligner/PC oracle selects earliest taken control transfer and masks the remaining suffix. | Length pattern × branch position/count × line crossing × outcome. |
| CPU12-V003 | Delay backing prediction; make it agree, beneficially override, or incorrectly override fast prediction. | Generation-qualified correction checker accepts only the current region and preserves older work. | Override class × latency × FTQ reuse × younger depth. |
| CPU12-V004 | Train TAGE provider/alternate, tag misses, usefulness aging, allocation, and history folding with controlled patterns. | Independent table/history transition model checks declared algorithm and saved lookup context. | Provider length × tag hit/miss × usefulness state × allocation/aging. |
| CPU12-V005 | Nest branches, squash wrong-path history, and commit branches long after lookup; include general exception flush. | Speculative/committed history oracle restores raw/folded history consistently and excludes discarded-path updates under policy. | Recovery cause × nesting × update stage × history wrap. |
| CPU12-V006 | Exercise indirect jumps with one/many correlated targets and BTB tag/branch-type aliases. | Architectural target oracle plus predictor monitor separates direction, presence, direct, and indirect errors. | Target fanout × context × BTB/indirect hit × target mismatch. |
| CPU12-V007 | RAS overflow/underflow, recursion, alternate-link-register hints, coroutine actions, and wrong-path returns. | RAS checkpoint/action model verifies repair and safe fallback without architectural dependence on prediction. | Action × depth boundary × checkpoint age × redirect. |
| CPU12-V008 | Decode discovers a branch omitted by BTB while younger prefetches and instruction responses are outstanding. | Post-fetch correction/epoch checker removes wrong-path delivery and accepts only matching-generation results. | Omitted branch type × response order × prefetched-region count. |
| CPU12-V009 | Repeated FTQ candidates share cache lines or outstanding misses; saturate prefetch resources before demand arrives. | Request-coalescing/priority ledger prevents duplicates and reserves defined demand/progress capacity. | Resident/outstanding/new × queue full × demand arrival × arbitration. |
| CPU12-V010 | Prefetch crosses unmapped, non-executable, or device pages; later demand either arrives or is squashed. | Permission/device oracle: prefetch causes no architectural trap or side-effect MMIO; demand reports its own precise fault. | Page condition × prefetch/demand × translation policy × eventual path. |
| CPU12-V011 | Race SFENCE.VMA/FENCE.I and ASID changes with walks, refills, and FTQ entries. | Translation/code epoch checker prevents stale executable installation after required synchronization. | Fence type × representation × phase × context change. |
| CPU12-V012 | Four-wide rename/retire encounters intra-bundle dependencies, resource shortages, and faults in every lane. | Prefix-transaction/precise-state checker preserves youngest-older mapping and stops at oldest fault. | Lane × accepted prefix × alias graph × shortage/fault. |
| CPU12-V013 | Sweep lookahead control near min/max thresholds with oscillating confidence and MSHR pressure. | Controller bounds and progress checker; policy changes cannot alter architectural results or overflow queues. | Degree × pressure × confidence × timely/late/useless prefetch. |
| CPU12-V014 | Reset with all FTQ consumers active and early/late predictor responses returning after reuse. | Reset identity ledger invalidates delivery/training ownership consistently and blocks ghost corrections. | Active cursor set × response type × epoch mismatch × reset duration. |

## Current independent unit campaigns

- `cpu12_aligner_tb`: byte-level oracle; all 128 offset × length-pattern cells, every fault lane and 768 permission holes.
- `cpu12_predictor_tb`: integer table reference, saved-context folds, provider/alternate/allocation/aging, all 36 RAS action × depth cells, indirect contexts, earliest taken selection and backing invalidation.
- `cpu12_frontend_tb`: public-event ownership ledger, byte/architectural-PC oracle, accepted prefixes, delayed transport, committed-before-observed recovery, fence epochs, nonbinding drops, lookahead pressure and precise straddling faults.
- Shared UVM core/SMP campaigns and generic WIDTH=4 backend tests supply architectural integration and rename/retirement obligations.

The current prefetch policy deliberately stays within a demand-authorized page. Cross-page prefetch walk allocation is outside that policy; permission checks and nonbinding behavior still apply to every issued candidate, while demand page crossing is binding and precise. A core cold reset resets its service/transport jointly; the coherent platform requires quiescence for a running hart reset. See [interface](verification/interface.md) and [public events](verification/events.md).

## Closure

Treat a perfect predictor as one test mode, not the default correctness assumption. Also force all prediction outcomes wrong and delay overrides beyond normal latency. Tiny FTQs and history buffers force generation and folding wraparound; large code footprints stress BTB/prefetch behavior. Cross fetch faults with compressed-boundary assembly.

Reduced formal targets include FTQ conservation, prefix delivery, stale-correction exclusion, history rollback, and nonbinding-prefetch safety. Progress assumes memory service and demand priority; it must not assume every prefetch completes before demand. Cover useful and wasted wrong-path fills separately because squashing instructions does not undo cache traffic.

Graduate with inherited suites, mandatory bins, checker-negative detection of early FTQ reuse and an obsolete refill, and [assessment](../../docs/assessment.md). Archive predictor-only versus full-core results separately, with lookup latency/state budget included. No measured accuracy percentage substitutes for precise recovery. Sources and historical claims are tracked in [sources](../../docs/sources.md).
