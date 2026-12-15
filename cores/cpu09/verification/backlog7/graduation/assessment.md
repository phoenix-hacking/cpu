# CPU9 advancement assessment

This assessment maps the unchanged `docs/assessment.md` criteria to executed, source-bound evidence. It does not assign a human oral-exam score or physical-design signoff. `qualification.json` carries the complete prerequisite and original-clause bindings.

## Mechanism, cost and contract

CPU9 removes CPU8's one-writer restriction by retaining successive architectural-name versions in the ROB. Each accepted instruction captures the youngest older producer's full lifetime identity or an already available value. The common bus wakes only the matching version. Retirement changes architectural state in program order; an older writer clears the map only when it is still that name's mapped owner. A redirect preserves its branch and every older instruction and rebuilds maps from the surviving prefix.

The original CPU9 lesson, preserved in the publication baseline archive, explains the distinct x5 versions and their separate consumers. The current implementation contract and original backend review retain SystemVerilog ownership, independent architectural oracles and canonical build/lint provenance. Data-in-ROB storage, repeated value comparisons and a single result bus cost area and bandwidth; long true dependences, head-only serial service and finite ROB capacity still limit overlap. Those limits remain visible in the recorded counters.

The original phrase "Force tag wraparound" is interpreted by the pre-existing supported contract: physical circular ROB slots wrap and are reused with distinct full 64-bit lifetime identities. The RTL asserts lifetime-token exhaustion instead of allowing token rollover. The earlier backlog3 products exercise zero/one/two intervening circular laps and legitimate stale replies. Neither those products nor graduation claim an executed 2^64-token wrap.

| Assessment / mandatory advancement criterion | Validated evidence |
| --- | --- |
| Supported contract and readable implementation | Original G001, production CPU9 SystemVerilog, preserved lesson and source guide |
| Inherited architecture/platform execution | Original G002: 56 canonical runs across seven tiers, including 32 positive UVM runs and two exact UVM negatives; pinned compiler/UVM/solver identities |
| Mandatory scenario bins | All twelve unchanged V rows and G004 complete interaction bindings; all 57 ordinary native covergroup bins reached with intentional failures excluded |
| Independent checker failure | Original G003 premature-map-clear and stale-value observers; actual slot-only matcher mutant; separate actual map-clear/lifetime formal mutants |
| Reproduced failure and repair | Original G005 actual serial-head defect and identical repaired replay; actual-source formal negative traces and repaired implications |
| Controlled benefit and resource limit | Original G006 five concurrent/serialized workload pairs with identical checked architectural retirement traces; eight-entry pressure reached |
| Recovery and lifetime interactions | 1,728 four-entry and 3,456 eight-entry adversarial cells, distinct version values, three source slots, all head positions, three age relations, offered dispatch widths, older retirement and four result timings |
| Formal safety and progress | G008 all 57 original obligations, reset/inductive properties, 16 reachable witnesses, actual source mutations, separate fair-service drain/ranking conditions |
| External platform integration | G009 unchanged production RTL, cold two-hart OpenSBI/Linux execution with per-hart privilege/translation events and shared atomic result |
| Reproducible teaching trace | Six raw five-phase traces, three age relations per geometry; exact extracted lifetime samples in `phase-traces.json` |

## Same-edge recovery and surviving ownership

The 5,184-cell supplement independently checks committed, older and younger values, source identities, ready bits, common-bus arbitration and the exact surviving prefix after every edge. Its legal age orders cover both producer/consumer surviving, consumer killed, or both killed. A killed producer with an older surviving consumer cannot arise because a consumer selects an older producer. Offered dispatches are rejected on the redirect edge; accepted dispatch and broadcast are observed before recovery when capacity permits. Losing responses remain held until accepted. After recovery all slots/names are reused before the selected legitimate late killed response returns. These are explicit supported-interface domains, not new exclusions.

## Five independently observed phases

The complete logs distinguish accepted dispatch, actual endpoint request acceptance, endpoint completion/presentation, common-bus acceptance, and ordered retirement. For each lifetime the parser requires unique ordered phases. Each of the six traces contains a complete surviving lifetime. Completion and broadcast may occur in the same cycle; they remain different events. The endpoint values in this backend supplement are prescribed opaque data; arithmetic/ISA correctness is supplied separately by the inherited suites.

| Geometry | Age relation | Token | Dispatch | Issue | Completion | Broadcast | Retirement |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 4 | 0 | 1 | 1754 | 1756 | 1757 | 1757 | 1758 |
| 4 | 1 | 1 | 7442 | 7444 | 7445 | 7445 | 7446 |
| 4 | 2 | 1 | 12957 | 12959 | 12960 | 12960 | 12961 |
| 8 | 0 | 1 | 2898 | 2900 | 2901 | 2901 | 2902 |
| 8 | 1 | 1 | 12330 | 12332 | 12333 | 12333 | 12334 |
| 8 | 2 | 1 | 21589 | 21591 | 21592 | 21592 | 21593 |

## Controlled measurements

Each row pairs the same production core and workload: normal concurrent dispatch versus a control admitting one outstanding instruction. Exact retirement traces and final architectural state agree. Workloads 0–4 are the versions, pressure, FP versions, serial memory and compressed-stream fixtures. Cycles are measured simulation costs, not physical frequency, application IPC, or a measured comparison against a different CPU8 implementation.

| Workload | Retirements per run | Concurrent cycles | Serial cycles | Concurrent maximum occupancy | Full cycles | Queue-full stalls |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 0 | 88 | 817 | 1216 | 8 | 642 | 521 |
| 1 | 180 | 898 | 1420 | 8 | 387 | 316 |
| 2 | 91 | 355 | 500 | 5 | 0 | 0 |
| 3 | 167 | 1426 | 2063 | 8 | 1082 | 997 |
| 4 | 106 | 541 | 922 | 8 | 285 | 264 |

The pressure fixture reaches all eight ROB entries and records 387 full cycles and 316 queue-full stalls. Full cycles and stall counts are distinct observations and are not added together. The complete original event streams, commands, configurations and observers remain in `backlog4/core/results.json` and its compressed logs.

## Reproduce the archive qualification

```sh
python3 tools/cpu09-backlog7-graduation.py check
python3 tools/cpu09-backlog7-graduation.py self-test
make graduation CPU=9
```

These commands require Python and the committed repository. They rederive the accepted archives and reject missing sources, changed commands, raw-log/coverage damage, incomplete prerequisites, shortened cell inventories, changed original clauses and missing trace phases. They do not rebuild simulators, rerun successful simulations or relaunch proof queries. The original replay commands and pinned tool identities remain in each prerequisite archive.

Formal scope remains the reviewed two-entry backend with four names per namespace and six allocated lifetimes, full-width values/identities, both dispatch/retirement lanes and all five FU ports. Arbitrary service delays are permitted for safety; progress requires the explicit fair-service assumptions. Physical timing, CDC/RDC, PPA, silicon behavior and unrestricted ISA/geometry certification are outside this curriculum evidence.
