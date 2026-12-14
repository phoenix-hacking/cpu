# CPU7 stage and reduced-formal qualification

The original G007 and G008 text remains unchanged. This campaign supplies the missing formal proofs and separate mechanism-rate reporting, then revalidates the previous architectural, native-UVM, privilege and coherent-SMP firmware evidence. It proposes ledger rows without editing the ledger. G009's external SBI/Linux/userspace obligation is separate; teaching firmware is never presented as that OS evidence.

## Original obligation mapping

| Obligation | Executed evidence |
|---|---|
| Contiguous acceptance and retirement; exclusive grants | All-input actual pairing-policy truth table; production-engine reset base and unbounded temporal induction of joint retirement, order/PC contiguity, distinct destinations and absence of mixed-unit pair effects |
| Operand delivery and forwarding priority | Pairing proof excludes intra-pair RAW/WAW hazards. A universally symbolic architectural-register index checks the exact committed integer/FP bank updates and lane write priority; inherited full-core RAW fallback traces retain ISA comparison. |
| Preserve older work on younger redirects | Every older instruction field and selected architectural register is unchanged throughout speculative prefetch. Executed retirement records and architectural next PC remain independent of arbitrary prediction inputs. A real engine mutation suppressing older retirement on a misprediction is rejected from reset. |
| Predictor may be arbitrarily wrong | Safety has no predictor or service assumptions. Thirteen formal covers include wrong accepted next PC, wrong resolution and prediction cancellation. The earlier actual wrong-predictor build preserves all 72 complete hart streams and 36 coherent snapshots while adding recovery in 32 cases. |
| Progress under fair units/memory | Separate temporal-induction theorem with explicit service/wake by the fourth waiting opportunity and strict ranking; fewer than 80 clocks between retire/trap events. Wake is required for WFI. Safety allows indefinite delays. |
| Pairability, faults, backpressure, mandatory bins | Prior all-input finite pairing product, 304 actual-core control/fault/serial/reset cells, all 95 ordinary native bins, independent predictor-unit and full architectural checkers |
| Inherited privilege/SMP; assessment | Complete archived 18-run CPU7 regression, including privilege and coherent two-hart firmware; previous failure/repair, trace/design review and controlled-width experiment gates remain required. |
| Broken squash or saved-history index detected | Current actual engine order, older-squash and lane-value mutants; prior compiled saved-index predictor failure; original RTL repaired and replayed |
| Separate mechanism measurements | New checked predictor-unit counters and existing complete per-hart architectural traces, described below |

## Measurements and scope

The checked predictor-unit workload resolves 16,675 conditional branches with 5,247 direction misses: **31.4663%**. Among 1,059 resolutions where both predicted and actual outcomes are taken, it records eight target misses: **0.75543%**. These are different denominators and describe the finite unit workload; they are not application miss-rate estimates.

The same-work width experiment has 139 hart-zero instructions plus one parked hart-one instruction. Hart-zero IPC therefore uses 139, rather than the aggregate 140 events. Independent work improves from 139/1,792 = **0.077567 IPC** to 139/1,532 = **0.090731 IPC**. Its 65 dual retirements occupy lane one in 65 of 74 retirement groups (**87.8378%**). The RAW-dependent experiment changes from 1,792 to 1,788 cycles (**0.077740 IPC**) and only one of 138 groups uses lane one (**0.72464%**). Both lane event counts per cycle are retained in machine-readable results. These are retirement occupancies; fetch bandwidth is not inferred.

Only simple integer ALU pairs are supported by this CPU. There is no mixed-unit pair, younger branch lane, or younger precise-fault lane. Illegal first-slot encoding with a valid second candidate remains reachable and is checked by the prior full-core observer. RAW-dependent groups serialize. The formal harness keeps actual compressed decoders and integer ALUs and conservatively replaces FP/MMU/CSR/PMP outputs with explicitly verified symbolic sources. It proves structural control and bank delivery, not a new unrestricted numerical, translation, memory-order, or ISA theorem. Existing source-bound semantic tests retain their finite scope. Cold reset includes platform ownership; no retained dirty-cache warm-reset contract is added.

## Reproduction

```
python tools/cpu07-backlog5-pairing.py check
python tools/cpu07-backlog5-engine.py check
python tools/cpu07-backlog5-metrics.py check
python tools/cpu07-backlog5.py check
python tools/cpu07-backlog5.py self-test
```

The component READMEs give full proof and observation replay commands. Portable checks require only Python, reparse authentic raw output and validate exact source, command, model, witness and repaired-result fingerprints. `run` on the final qualifier writes only the qualification and proposed rows. All previous archives and validators remain unchanged. The project's assessment and source documents are included in the qualification fingerprint.
