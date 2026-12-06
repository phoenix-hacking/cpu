# Real-fabric invalidation and reader replay

`cores/cpu11/tb/cpu11_snoop_tb.sv` is a complete two-hart test of the CPU11 memory contract. CPU12 runs the same test through its local `cpu12_snoop_tb.sv` wrapper, with four-wide dispatch/retirement and independent frontend ownership monitors. The manifest tier is `soc`.

## Why this test exists

A cache-coherence test can pass without invalidating a speculative load. The concurrent inherited SMP program checks coherent atomics, privilege transitions, remote instruction/translation synchronization, and interrupt delivery; it does not by itself guarantee a completed load is still in flight when a remote write occurs. This focused test makes that timing condition a requirement.

Hart 0 starts an older DIV, two loads from the same physical word, and three dependent arithmetic instructions. The test applies the core's public `commit_ready_i` backpressure after observing the DIV issue. Execution continues while retirement pauses. Hart 1 stays in reset from global reset, so it owns no prior memory transaction or dirty state.

Only after both loads and all three dependent instructions have completed with the old bytes does the test release hart 1. Hart 1 runs real RISC-V instructions and executes one ordinary store to the shared word through its core, private MSI cache, coherent fabric, and shared L2. No internal cache or queue state is forced, and the memory agent does not inject a synthetic invalidation.

| Observation | Before the remote write | After replay |
| --- | ---: | ---: |
| Shared 64-bit word | 17 | 99 |
| First load, `x5` | 17 | 99 |
| Dependent `x6 = x5 + 1` | 18 | 100 |
| Second load, `x7` | 17 | 99 |
| Dependent `x8 = x6 + x7` | 35 | 199 |
| Transitive dependent `x9 = x8 + 2` | 37 | 201 |
| Older `x4 = 1000 / 7` | 142 | 142 |

The test requires an inclusive recovery at the oldest invalidated reader. It checks that both old load generations and all three independently completed dependent generations are killed. The replacement loads and arithmetic must complete with new dynamic tokens and the independently calculated values above. Only then does the test release retirement and compare the complete architectural stream against the independent ISA model.

## Independent observations

The shared `smp_owners` model records exact dynamic instruction identities and independently selects register versions and the youngest older writer for each memory byte. A cache request first offered to the cache retains a provenance snapshot even if an older store retires while that request is held. The monitor samples new offers after the clock edge and before processing that edge's registered retirements, which matches the ownership boundary without copying the implementation's forwarding choice.

The CPU6 `coherent_model` independently updates shared bytes and reservations from actual fabric events. The test compares private-cache bytes and MSI ownership invariants against that ledger. The peer store is also checked against the next instruction and operands in hart 1's independent architectural model. The model marks readers contaminated from the observed remote write, and the normal retirement guard rejects any contaminated reader that reaches retirement before recovery.

CPU12 adds an independent ledger for region generations, instruction tokens, accepted fetch requests, commits, squashes, and releases. Its wrapper requires all region, token, and transport obligations to drain before finishing. IRQ and fence occurrence requirements are disabled for this specific program because it contains neither; the underlying ownership and recovery checks remain active.

## Mandatory run conditions

Both manifests define conservative, blind, and Store-Set policies, each with no added memory delay and with a maximum external response delay of 31 cycles. A passing `CPU11_SOC_PASS` marker must include nonzero real invalidations and replays, two old and two corrected loads, three completed old descendants, three squashed descendants, and three corrected descendants. The final program must retire without traps or interrupts and perform exactly one coherent peer store.

The initial cold-held hart is checked continuously for zero retired instructions and zero architectural owners. The test does not assert reset on an already running hart; warm reset still requires the separate quiesce protocol and tests.

## Scope

This is measured evidence for the completed-reader/remote-store recovery case and its transitive dependent work under the six declared policy/timing configurations. It complements the cache unit's invalidated-MSHR generation races, the LSQ unit's late-address/alias/forwarding cases, and the inherited concurrent SMP program. It does not establish every load-order/probe-position/fence interaction, exhaustive RVWMO event-graph closure, arbitrary coherent DMA behavior, or an unbounded liveness proof. Those obligations remain explicit in the requirement matrix.
