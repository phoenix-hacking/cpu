# CPU2 verification plan

**Status:** planned; no CPU2 DUT or executed CPU2 regression is claimed. [Lesson](README.md). Inherit all applicable [CPU1 scenarios](../cpu01/verification.md), adapting timing assumptions while retaining identical architectural obligations.

## Environment

Use the shared [UVM flow](../../docs/uvm.md) and [verification contract](../../docs/verification.md). Retain the independent sequential SV interpreter. Add passive per-stage monitors, valid/stall/kill checking, a dynamic instruction-identity ledger, and programmable instruction/data memory agents. The pipeline checker reasons about identity and age; it does not reconstruct correctness by duplicating the DUT's forwarding mux code.

The following stable scenario IDs define required tests. Properties and covergroups use the ID as a prefix. All hardware models and UVM code are SV.

| ID | Stimulus and required behavior | Checker / assertion or formal obligation | Coverage |
|---|---|---|---|
| CPU02-V001 | Back-to-back ALU producer/consumer at dependency distances 1–4, both sources, and both register aliases. | Independent expected-value ledger; youngest eligible older producer must supply each source. | Source port × distance × producer stage × ALU class. |
| CPU02-V002 | Two successive writers to one register followed by a consumer while both results are forwardable. | Check consumer receives newest older value; reduced proof of forwarding priority using arbitrary distinct producer values. | Both match / one match / neither × destination zero × stall. |
| CPU02-V003 | Load immediately followed by arithmetic, branch, address generation, and store-data consumption under variable response latency. | Consumer cannot use unavailable load data; eventual retirement matches ISA model without duplicate issue. | Consumer kind × source port × hit/long wait × dependency distance. |
| CPU02-V004 | Delay store address and store data with separate preceding producers; forward each independently. | Byte-memory scoreboard checks address/data from the intended instructions and exactly one accepted write. | Address dependency × data dependency × simultaneous forwarding × backpressure. |
| CPU02-V005 | Resolve taken branches with younger register writes, stores, illegal words, and faulting fetches in every pipeline position. | All younger architectural effects suppressed; target instruction retires once; wrong-path faults never trap. | Killed class × stage × branch condition × memory acceptance state. |
| CPU02-V006 | Cause a load fault with older completions and younger valid instructions; vary fault response timing. | Precise-state reference checks oldest fault PC and older-only effects; no younger store escapes. | Fault type × older writeback coincidence × younger instruction class. |
| CPU02-V007 | Coincide branch redirect, load wait, stage backpressure, and writeback. | Explicit event-priority checker; killed valid bits cannot be preserved merely because a stage stalls. | Redirect × stage-stall vector × valid vector; reachable combinations documented. |
| CPU02-V008 | Return instruction/data responses after a redirect and after the destination buffer is reused. | Transaction-generation ledger; stale responses cannot populate new instruction state. | Response channel × old/new epoch × buffer reuse × redirect depth. |
| CPU02-V009 | Stress shared memory/ALU resources with alternating loads, stores, jumps, and arithmetic. | Resource grants exclusive; stalled instructions retain PC/operands/control until acceptance. | Contending classes × resource owner × grant loser. |
| CPU02-V010 | Branch comparisons depend on an ALU or load; JALR depends on a newly written target register. | ISA next-PC oracle verifies forwarded comparison/target values and link write at the proper boundary. | Control kind × source producer × taken/untaken × alignment fault. |
| CPU02-V011 | Run the same generated program with randomized bubble/stall patterns and compare retirement streams. | Metamorphic architectural equivalence: PC, instruction, result, memory and trap traces agree despite timing changes. | Empty/full pipeline × stall location × instruction mix × signature. |
| CPU02-V012 | Reset with each stage occupied, accepted memory outstanding, and a simultaneous redirect/writeback. | Reset contract plus ownership tracker prevents post-reset ghost retirement and stale writes. | Occupied-stage mask × request acceptance × reset/redirect coincidence. |

## Recovery, formal, and coverage closure

Cross each hazard class with a redirect or fault at a reachable nearby age. Independently delay instruction and data channels so that tests do not accidentally assume lockstep progress. Use very small queues and distinct instruction identities to make reuse frequent. A progress assertion requires a stated bound or fairness assumption for external memory; it cannot assume an arbitrarily stalled bus will finish.

Reduced formal targets include no double retirement, no younger effect after a fault, forwarding priority, and preservation of stalled state. Cover valid antecedents and reset exit. Deliberately mutate one forwarding priority and one kill-versus-stall rule in controlled checker-validation experiments; both must be detected.

Graduate only when inherited ISA cases and all mandatory stage bins pass with archived configuration, seed, command, and trace evidence. Explain unreachable crosses, review coverage exclusions, and report gate status according to [assessment](../../docs/assessment.md). A throughput increase is accepted only with the same committed program result. See [sources](../../docs/sources.md) for architectural and historical authority.
