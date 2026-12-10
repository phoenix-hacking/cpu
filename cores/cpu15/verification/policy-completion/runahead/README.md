# Software-controlled runahead in the policy core

This fixture executes fetched RV64 software on the new six-wide `cpu15_policy_core`. It checks the architectural effects of the committed custom control CSR, the external enable pin as a hard cap, and the actual checkpoint, exploration, response ownership and restoration machinery. The main `policy-completion/run.py` runner owns compilation, source binding, retained execution evidence and archive validation.

## Finite profiles

Each seed executes three cold-reset programs. Every program first computes the data base, writes `x4`, and executes `CSRRW x0,0x7c0,x4` through the real serializing instruction path. The external value-prediction pin is zero in every profile.

| Profile | Software control value | External runahead pin | Required runahead outcome |
|---|---:|---:|---|
| Software disabled | 1 | 1 | No entry, pseudo execution, prefetch or restoration |
| Software enabled | 3 | 1 | Exactly one actual epoch and restoration |
| External hard cap | 3 | 0 | No entry, pseudo execution, prefetch or restoration |

Each program has 63 architectural retirement records, including its terminal breakpoint, and 11 physical architectural stores. The enabled and hard-capped programs contain identical instructions. The fixture compares their complete retirement records, including all destination values, memory operations, branch outcomes and trap state. The software-disabled program has a different immediate control value and therefore receives a separate independent architectural check rather than an invalid bit-for-bit comparison.

All profiles use the same real memory-provider hold policy. A genuine architectural head-load transaction remains outstanding for at least 2,000 cycles, exceeding the configured runahead threshold of 128. The held transaction is an accepted physical request; the fixture does not force internal core state or manufacture a cache miss.

## Independent checks

The architectural reference executes the fetched program, including the custom CSR semantics. The pre-edge policy write event must identify the unique oldest fetched CSR, and its matching retirement must appear immediately after that edge. The committed control remains at reset value until that event. The resulting control and software label must equal the independent reference state. The effective controls must combine the committed mask with the external pins on every monitored cycle.

The enabled profile checks the complete allocated trigger owner, a 4,096-bit integer/FP checkpoint, acknowledgement ordering, independently decoded exploratory instructions and poison ancestry, temporary-store byte history, and exact restoration. The owner domain must remain `0x3000`, representing bare machine privilege and software label zero. Accepted exploratory requests and returned responses are checked against complete parent/serial ownership and actual physical memory traffic. No architectural store or architectural retirement is permitted during exploration. The original trigger returns after restoration and cannot complete its killed architectural owner; the retried load must retire with a fresh owner.

`native-inventory.json` declares ten ordinary native coverage bins and two illegal bins. Ordinary credit comes from three completed profiles and seven checked events: committed software write, policy/reference agreement, zero entry under software disable, zero entry under the external cap, enabled epoch with the correct domain, exact restoration with a fresh retry, and equality of the complete enabled/capped architectural traces. Native counts are checked by the encompassing runner rather than inferred from the pass marker.

The initial native pilots passed both declared seeds. Each observed 189 architectural records, 63 enabled/capped trace comparisons, 33 coherent stores, one checkpoint/restoration, 24 pseudo instructions, 25 exploratory instruction fetches, two data prefetches and 27 exploratory responses. Each profile's actual trigger latency was 2,002 cycles. Both native databases contained exactly the ten declared ordinary bins, all hit, and two illegal bins, both zero.

| Pilot seed | Cycles | Independent checks | Physical reads |
|---|---:|---:|---:|
| 1 | 12,111 | 191,750 | 198 |
| 42 | 12,099 | 190,747 | 200 |

These pilot counts are an implementation check. The enclosing source-bound certificate and its archived native run remain the acceptance authority. `config.json` additionally binds each profile's identity and exact architectural/exploratory populations, requires the long-latency stimulus independently, and reconciles case totals to the complete-run metrics.

## Provenance and limits

The core fixture derives from the previously qualified wave-three integration test. `origins.json` records the unchanged source identities. The independent exploratory shadow and coherent memory provider are reused unchanged; all policy adaptation is local to this directory and the separately owned policy RTL/reference files.

This is a finite three-profile software-policy check at six-wide dispatch, 16 ROB entries, machine privilege, bare translation and label zero. It does not claim a sweep of privilege/domain changes during every runahead recovery phase, combined value-prediction/runahead software transitions, arbitrary provider fairness, four-wide execution, or CPU15 stage graduation. The enclosing policy campaign separately checks CSR forms, access rights, value-prediction policy and domain changes.
