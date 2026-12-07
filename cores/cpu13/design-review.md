# CPU13 design review: less internal work, original architectural boundaries

CPU13 adds canonical LUI/ADDI fusion and a decoded-operation cache to CPU12's four-wide frontend. The implementation keeps the original instruction, ownership, permission and retirement contracts. The [implementation contract](verification/contract.md) defines supported configurations; [validation](validation.md) distinguishes the executed results from remaining qualification work.

## What a fused pair still owns

For `lui x5,0x12345; addi x5,x5,0x678`, the first architectural result is `0x12345000` and the second is `0x12345678`. CPU13 retains two ROB entries, two physical destinations and two retirement boundaries. Its fused unit accepts one execution request and returns two separately backpressured results. Removing one execution request does not remove an architectural instruction.

The second instruction's source is the first instruction's new physical version. Its internal dependency is checked explicitly by the independent monitors. Other consumers still obey ordinary readiness and lifetime rules. A direct branch to the ADDI executes against the current architectural source instead of replaying a cached LUI.

### Annotated real late-single-step witness

The compressed [solver waveform](verification/teaching/fusion-late-step.vcd.gz), [extracted observations](verification/teaching/fusion-late-step.json) and [origin record](verification/teaching/origin.json) preserve an actual cover witness from the original [GitHub formal job](https://github.com/phoenix-hacking/cpu/actions/runs/47898076010). It was produced for `fusion-backend-retire`, with the actual reduced backend and an 18-step bound. This teaching artifact has its own recorded source revision and raw waveform hash; it is separate from current graduation validation.

| Time in witness | Observed state/event | Meaning |
|---:|---|---|
| 10 ns | Allocation cover reached; single-step low | The original pair is offered before observation mode changes. |
| 20 ns | Both original owners live; single-step high | A late mode change must preserve the already allocated first boundary. |
| 30 ns | Fused-acceptance cover reached | One fused operation may execute for the already owned pair. |
| 40 ns | One fused operation counted; both owners remain live | Execution count and retirement count have separate meanings. |
| 50 ns | Single-step high; retirement token 1 present and token 2 absent; first-boundary cover reached | Only the LUI's architectural boundary is offered for retirement. |
| 60 ns | First-retired flag high, second-retired flag low, retired count 1, only second owner live | The intermediate architectural boundary has been preserved. |

The displayed time spacing is the solver waveform's presentation of bounded steps, not a measured CPU clock period or timing result. Interpret the table after reset; pre-reset outputs are unconstrained.

The solver chose zero immediates in this witness: raw encodings `0x000002b7` and `0x00028293`. Both arithmetic values are therefore zero. The waveform demonstrates separate ownership and retirement, not distinct nonzero arithmetic results. It ends after the first retirement; the second retirement is a separate formal cover and is also checked by the directed and full-core simulations. The numerical example above is an explanatory example, not a transcription of this waveform.

Re-extract and verify every table input from the preserved waveform with:

```sh
python3 tools/cpu13-teaching-trace.py --check
```

## What a decoded-cache hit saves

The cache sits after authorized-byte fetching and alignment. A hit must match current original encodings, PCs, lengths, valid slots, decode context and code epoch. It saves ordinary decode work while retaining instruction translation and execute-permission checks. Dynamic physical names and predictor checkpoints are never reusable cache payloads.

An accepted frontend enqueue owns the consumed slots. Lookup, hit, pending capture and installation are different events. Context invalidation or an obsolete epoch rejects a pending fill before it can reinstall stale decoded code. The [observation guide](verification/events.md) describes that ordering, and the actual Sv39/PMP context fixture checks translation, aliases and permission revocation in the full core.

## Measured four-mode comparison

The [measured experiment certificate](verification/evidence/decode-experiments.json) records 320 full-core observations: ten programs, four feature modes, two single-step settings, two memory delays and two seeds. Every run checks original retirement traces and architectural state with an independent SystemVerilog interpreter. The cache used for this architectural experiment has 16 sets and four ways; the default-capacity experiment below uses the actual four-set/two-way configuration.

For profile 0, seed 1, normal retirement and zero configured memory delay:

| Fusion | Decoded cache | Architectural instructions | Cycles | Execution requests | Cache-hit operations | Decoder-active cycles | Active decoder lanes |
|---|---|---:|---:|---:|---:|---:|---:|
| Off | Off | 86 | 211 | 87 | 0 | 43 | 155 |
| On | Off | 86 | 211 | 80 | 0 | 43 | 155 |
| Off | On | 86 | 211 | 87 | 69 | 20 | 65 |
| On | On | 86 | 211 | 80 | 69 | 20 | 65 |

The cache reduces decoder-active cycles by 53.5% and active decoder lanes by 58.1% in this one configuration. Fusion reduces accepted execution requests. Neither feature improves this run's cycle count. The counters measure activity, including relevant speculative work and the terminal record where defined; they are not interchangeable with retired ISA instruction count or physical energy.

Profile 1 is a useful counterexample to assuming fusion always improves speed. With the same seed, normal retirement and zero delay, enabling fusion changes 247 cycles to 256 cycles, even as execution requests fall from 114 to 96. Enabling only the cache leaves runtime at 247 cycles and changes decoder-active cycles from 69 to 29. The fixture contains mixed compressed and uncompressed fusion candidates; execution arbitration and retirement still determine runtime. These observed regressions remain in the results.

## Default-capacity and alignment experiment

The independent capacity fixture records another 96 observations: three loop sizes, four halfword alignments, four feature modes and two seeds. Each loop runs 24 iterations with the same architectural checks. The following subset uses seed 1 and offset zero, comparing both features disabled with cache only and with both enabled:

| Original loop-body instructions | Mode | Cycles | Execution requests | Decoder-active cycles | Hit operations within loop | Fresh operations within loop |
|---:|---|---:|---:|---:|---:|---:|
| 16 | Both off | 586 | 389 | 197 | 0 | 407 |
| 16 | Cache only | 588 | 389 | 120 | 169 | 238 |
| 16 | Both on | 588 | 342 | 121 | 127 | 280 |
| 32 | Both off | 1,097 | 773 | 366 | 0 | 791 |
| 32 | Cache only | 1,095 | 773 | 335 | 113 | 678 |
| 32 | Both on | 1,044 | 591 | 323 | 83 | 708 |
| 48 | Both off | 2,607 | 1,155 | 417 | 0 | 1,152 |
| 48 | Cache only | 2,606 | 1,155 | 354 | 189 | 963 |
| 48 | Both on | 2,592 | 1,033 | 355 | 189 | 963 |

Nominal capacity is eight entries of four fixed slots. It is not a promise that an arbitrary 32-instruction loop will fit. Starting PCs map to sets using `(pc >> 1) % SETS`; mixed lengths, valid masks, alternate grouping and branch termination affect usable capacity. In the 16-instruction cache-only example, the fixture observes 19 distinct group identities and 111 replacements despite reaching all eight resident entries. The certificate retains per-set group counts, full/partial group counts and peak occupancy so that conflicts are visible.

## Review conclusions and limits

CPU13 demonstrates that decode reuse, execution reduction and architectural instruction count require separate measurements. A useful hit rate can reduce decoder activity without reducing cycles; a fused operation can introduce a scheduling tradeoff; and nominal slot capacity can overstate useful code capacity.

Partial-hit merging and compaction remain disabled under the original conditional requirement V008. The implementation has an explicit single-step observation input, not a complete Debug Module. The finite simulation products and reduced bounded proofs do not establish arbitrary-program correctness, universal memory-model compliance, an OS boot, physical timing/power closure or absence of timing channels. The qualification records state exactly which obligations ran.
