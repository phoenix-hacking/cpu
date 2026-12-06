# CPU2 verification plan

**Status:** executable CPU2 RTL, standalone and UVM suites, with recorded passing campaigns; complete functional-bin and formal closure are not claimed. See the [validation report](validation.md), [machine-readable evidence](verification/evidence/summary.json), and [executable contract](verification/contract.md). Inherit applicable [CPU1 scenarios](../cpu01/verification.md), adapting timing assumptions while retaining the same architectural obligations. [Lesson](README.md).

## Run and read the evidence

```sh
make test CPU=2 SEED=1
make uvm CPU=2 TEST=cpu02_hazard_test SEED=1
make regress CPU=2
make coverage CPU=2
make report CPU=2
make regress-all
```

The [standalone suite](tb/cpu02_tb.sv) has exercised all twelve scenario IDs, all 40 base operations and 13 illegal-encoding classes. It uses an independent architectural interpreter, accepted-data-access checking, final byte-memory comparison, per-scenario counters and timing/metamorphic cases. A scenario counter records that a scenario ran; it does not establish every cross or formal obligation in the table below. Exact run totals, seeds, mutation outcomes and exclusions belong to the linked evidence.

The [UVM package](verification/uvm/cpu02_uvm_pkg.sv) provides smoke, random, hazard, redirect, fault, reset and latency classes. All seven passed at seeds1 and42: fourteen positive runs completed 188 programs and compared 8,376 retirements. Two checker-negative runs were rejected with their required `CPU02_DIFF` and `CPU02_FETCH_OWNER` signatures; their coverage is excluded. The separate RTL campaign detected both deliberately broken forwarding-priority and kill-versus-stall implementations.

Positive UVM runs now hit **70 of 70 defined covergroup bins**. The common UVM program executes AUIPC followed by a dependent ADDI; the independent reference checks the actual instruction PC and produced value. This closes the former AUIPC integration hole. The seventy implemented bins do not enumerate every planned cross below; the [requirements ledger](verification/requirements.json) retains those obligations separately.

## Environment

Use the shared [UVM flow](../../docs/uvm.md) and [verification contract](../../docs/verification.md). Retain the independent sequential SV interpreter. The implemented environment observes separate instruction/data requests, responses and retirement, with pipeline identity and hazard observations. Use passive per-stage monitors, valid/stall/kill checking, a dynamic instruction-identity ledger, and programmable instruction/data timing to close the requirements below. The pipeline checker reasons about identity and age; it does not reconstruct correctness by duplicating the DUT's forwarding mux code.

The accepted-data-request scoreboard checks permission against precomputed architectural accesses. The instruction monitor independently assigns fetch owners; every IF admission must match the accepted PC and completed word before entering the admitted/killed ledger. This catches a wrong owner even between identical NOPs. UVM random programs complement the standalone paired-image metamorphic test; the UVM reset test's four trigger classes complement the standalone ten-phase matrix. Neither substitutes for every requested coincidence cross.

The following stable IDs define the full scenario requirements, including obligations beyond the current execution evidence. Properties and covergroups should retain the scenario association. All authored hardware models and UVM code are SystemVerilog.

| ID | Stimulus and required behavior | Checker / assertion or formal obligation | Coverage |
|---|---|---|---|
| CPU02-V001 | Back-to-back ALU producer/consumer at dependency distances 1–4, both sources, and both register aliases. | Independent expected-value ledger; youngest eligible older producer must supply each source. | Source port × distance × producer stage × ALU class. |
| CPU02-V002 | Two successive writers to one register followed by a consumer while both results are forwardable. | Check consumer receives newest older value; reduced proof of forwarding priority using arbitrary distinct producer values. | Both match / one match / neither × destination zero × stall. |
| CPU02-V003 | Load immediately followed by arithmetic, branch, address generation, and store-data consumption under variable response latency. | Consumer cannot use unavailable load data; eventual retirement matches ISA model without duplicate issue. | Consumer kind × source port × hit/long wait × dependency distance. |
| CPU02-V004 | Delay store address and store data with separate preceding producers; forward each independently. | Byte-memory scoreboard checks address/data from the intended instructions and exactly one accepted write. | Address dependency × data dependency × simultaneous forwarding × backpressure. |
| CPU02-V005 | Resolve taken branches with younger register writes, stores, illegal words, and faulting fetches in every reachable pipeline position. | All younger architectural effects suppressed; target instruction retires once; wrong-path faults never trap. | Killed class × stage × branch condition × memory acceptance state. |
| CPU02-V006 | Cause a load fault with older completions and younger valid instructions; vary fault response timing. | Precise-state reference checks oldest fault PC and older-only effects; no younger store escapes. | Fault type × older writeback coincidence × younger instruction class. |
| CPU02-V007 | Coincide branch redirect, load wait, stage backpressure, and writeback. | Explicit event-priority checker; killed valid bits cannot be preserved merely because a stage stalls. | Redirect × stage-stall vector × valid vector; reachable combinations documented. |
| CPU02-V008 | Return an accepted wrong-path instruction response after a redirect; reuse the fetch buffer and accept a replacement request on the old response's completion edge. | Request-ownership and dynamic-identity ledger; discarded responses cannot populate target instruction state. Apply the declared one-credit data and joint-reset contracts. | Old/discarded/current ownership × buffer reuse × held request × response/replacement coincidence. |
| CPU02-V009 | Stress shared stage/ALU resources and independently stalled instruction/data ports with alternating loads, stores, jumps, and arithmetic. | Resource grants exclusive; stalled instruction identity/control and offered bus payload remain stable. Any retained EX operand refresh must come from its correct older producer. | Contending classes × resource owner × grant loser × WB drain during EX stall. |
| CPU02-V010 | Branch comparisons depend on an ALU or load; JALR depends on a newly written target register. | ISA next-PC oracle verifies forwarded comparison/target values and link write at the proper boundary. | Control kind × source producer × taken/untaken × alignment fault. |
| CPU02-V011 | Run the same generated program with randomized bubble/stall patterns and compare retirement streams. | Metamorphic architectural equivalence: PC, instruction, result, memory and trap traces agree despite timing changes. | Empty/full pipeline × stall location × instruction mix × signature. |
| CPU02-V012 | Reset with each stage occupied, accepted memory outstanding, and a simultaneous redirect/writeback. | Reset contract plus ownership tracker prevents post-reset ghost retirement and stale writes. | Occupied-stage mask × request acceptance × reset/redirect coincidence. |

## Configuration boundaries and remaining closure

The implemented MEM stage is blocking and in order. An unresolved older data access prevents a younger branch from redirecting, so a speculative younger data response surviving that redirect is not a reachable configuration. The instruction path does have accepted wrong-path responses and tests their discard. The ports carry no external transaction generation: reset cancels both core and endpoint ownership together. Independently resetting only the core while retaining old fabric responses is outside this contract, not a passed stale-response test.

The stage still owes per-bin functional-cross closure, reviewed unreachable combinations, formal evidence and physical timing evidence before graduation. An observed instruction sequence, a passing assertion on that sequence, and a proof over all allowed sequences are different evidence. The [PDF audit](../../docs/source-pdf-update.md) confirms these CPU2 obligations against the actual canonical and revised recovery PDFs.

## Recovery, formal, and coverage closure

Cross each hazard class with a redirect or fault at a reachable nearby age. Independently delay instruction and data channels so that tests do not accidentally assume lockstep progress. Use very small queues and distinct instruction identities to make reuse frequent. A progress assertion requires a stated bound or fairness assumption for external memory; it cannot assume an arbitrarily stalled bus will finish.

Reduced formal targets include no double retirement, no younger effect after a fault, forwarding priority, and preservation of stalled state. Cover valid antecedents and reset exit. Deliberately mutate one forwarding priority and one kill-versus-stall rule in controlled checker-validation experiments; both must be detected.

Graduate only when inherited ISA cases and all mandatory stage bins pass with archived configuration, seed, command, and trace evidence. Explain unreachable crosses, review coverage exclusions, and report gate status according to [assessment](../../docs/assessment.md). A throughput increase is accepted only with the same committed program result. See [sources](../../docs/sources.md) for architectural and historical authority.
