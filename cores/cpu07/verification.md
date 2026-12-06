# CPU7 verification plan

**Status:** an executable CPU7 width/prediction milestone and its standalone, unit and UVM environments are implemented. Full graduation and mandatory-cross/formal closure remain open. The [implementation contract](verification/contract.md) documents the serialized group scheduler; the [test mapping](verification/tests.md) and [validation record](validation.md) identify executed evidence. [Lesson](README.md). Inherit [CPU6](../cpu06/verification.md), exercising both one-active-hart and two-active-hart configurations.

## Environment

Extend the [SV/UVM environment](../../docs/uvm.md) with bundle/lane monitors, a pairing-policy checker, register-port arbitration monitors, and a predictor reference state machine. Preserve per-instruction retirement records. The checker must validate the architectural stream independently of whether the DUT paired instructions; lane count cannot replace instruction identity. Apply the common [verification rules](../../docs/verification.md).

| ID | Stimulus and required behavior | Checker / assertion or formal obligation | Coverage |
|---|---|---|---|
| CPU07-V001 | Issue independent pairs from every implemented instruction class and structural resource combination. | Pairing oracle checks accepted lanes have all required exclusive/shared resources and preserve order. | Older class × younger class × accepted 0/1/2 × resource conflict. |
| CPU07-V002 | Older destination aliases each younger source, including load, branch, store-address, and store-data dependencies. | Value/age checker enforces defined same-bundle bypass or pair rejection; never use stale ARF data. | Dependency source × producer class × bypass/reject × destination zero. |
| CPU07-V003 | Pair same-destination writers and older-read/younger-write combinations. | Explicit WAW/WAR policy checked against sequential ISA state; no hidden younger-wins fault-order bug. | Alias kind × write-port conflict × older fault × policy result. |
| CPU07-V004 | Place conditional branches and JAL/JALR in either or both lanes with both direction outcomes. | Earliest control transfer masks younger instructions; older instruction survives younger redirect. | Branch lane × branch pair × outcome × target alignment. |
| CPU07-V005 | Fault either lane while the other succeeds; inject interrupts at partial completion/retirement. | Retirement prefix and precise-state checker prohibits younger effects beyond oldest fault. | Fault lane × other-lane class × completed mask × interrupt coincidence. |
| CPU07-V006 | Backpressure different pipeline resources with one valid lane and two valid lanes. | Per-lane valid/identity stability; acceptance cannot consume resources for an unaccepted instruction. | Valid mask × stall source × accepted prefix × redirect. |
| CPU07-V007 | Train bimodal counters with strongly biased, alternating, loop-exit, and colliding-PC patterns. | Independent predictor transition checker plus architectural branch resolution; counters saturate correctly. | Counter state × actual outcome × alias class × prediction result. |
| CPU07-V008 | Train gshare with correlated branches; delay retirement and squash wrong paths. | Saved lookup-index/history checker verifies training context and speculative-history repair. | History pattern × update latency × correct/miss × nested redirect. |
| CPU07-V009 | Exercise BTB misses, tag aliases, wrong types/targets, and branch positions inside mixed-length fetch groups. | Next-PC/branch-position oracle treats direction and target failures separately. | BTB hit/miss × tag/type × branch offset × C/32-bit length. |
| CPU07-V010 | Nested calls/returns, alternate link register, RAS overflow/underflow, and wrong-path calls. | RAS action/recovery model checks hints, fallthrough PC length, and safe fallback on missing prediction. | Push/pop/pop-plus-push × depth boundary × redirect × link register. |
| CPU07-V011 | Compete two memory/FP requests for a single port/unit while another pipeline result completes. | Grant exclusivity and value retention; no accepted lane silently disappears when resource availability changes. | Request classes × granted lane × completion coincidence × backpressure. |
| CPU07-V012 | Reset or redirect with partially occupied bundles and outstanding fetch/data/predictor responses. | Generation and reset-domain ledger prevents old lane/BTB response reuse and ghost retirement. | Valid mask × response type × reset/redirect × slot reuse. |

## Closure

Generate programs with deliberately high pairability and programs with a controlled dependency every other instruction. Random programs dominated by branches or cache misses may never exercise sustained two-lane acceptance. Cross pairing decisions with same-cycle faults and backpressure; retain separate predictor-only tests and architectural integration tests.

Reduced formal targets are contiguous-prefix acceptance/retirement, exclusive resource grants, forwarding priority across lanes, and preservation of older work on younger redirects. A predictor may be arbitrarily wrong in architectural proofs; correctness cannot depend on a minimum prediction accuracy. Progress requires fair functional units and memory.

Graduate with inherited privilege/SMP tests, all mandatory pairing/prediction bins, and [assessment evidence](../../docs/assessment.md). Demonstrate that a deliberately wrong predictor leaves the architectural result unchanged, while a broken squash or saved-history index is detected. Report lane utilization, architectural IPC, and direction/target miss rates separately. Cite [sources](../../docs/sources.md) for the ISA and prediction mechanisms.
