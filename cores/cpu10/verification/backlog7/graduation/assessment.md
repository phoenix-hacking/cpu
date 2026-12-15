# CPU10 advancement assessment

The preparation record validates the earlier simulation evidence below. G007 remains open until `qualification.json` and its registered proposal additionally validate the complete G008 formal and G009 external OS prerequisites. No human oral-exam score or physical signoff is assigned.

## Mechanism, lifetime and cost

CPU10 moves speculative integer/FP values out of CPU9's data-in-ROB storage into distinct physical register files. The speculative map selects the youngest older writer; the committed map names precise architectural state. The ROB retains destination/stale ownership, completion, exceptions and program order. Its result-value field remains zero. Retirement updates the committed map and releases the superseded committed location at the defined safe event.

A value can remain live after a newer writer changes the speculative map. A previously renamed consumer still names the older physical value, and a pending store can retain it as data. Generation identities prevent stale writeback to a new owner; they cannot recover old data that was prematurely overwritten. V001, V009 and V010 check these separate identity/data duties.

The immutable original lesson in `original-lesson.md.gz` gives the four-instruction x1/x2/x3 example and its ownership table. It is an instructional derivation, not a newly measured cycle trace. The final formal prerequisite supplies a separately identified reset-reachable witness for the annotated teaching trace. The inherited suites supply actual ISA arithmetic.

The PRFs remove retirement value copies but add free/owned/busy state, speculative and committed maps, register ports and lifetime verification. The transparent combinational map/free-set reconstruction has wiring and selection costs that grow with window and PRF size. More registers alone cannot remove true dependence chains, the single result bus, finite ROB, or head-only memory/CSR/device service.

## Exact implemented policy

| Topic | Supported rule and evidence |
| --- | --- |
| Default geometry | Eight ROB entries and 48 integer/48 FP registers; pressure campaigns deliberately use 36/36 and 33/33 |
| Integer zero | Physical zero is permanently reserved for x0; integer x0 destinations never allocate |
| FP zero | f0 is an ordinary writable name in its own namespace |
| Physical aliases | Move elimination is disabled; copies allocate distinct destinations and V011 checks that baseline |
| Safe release | Committed mappings and surviving unretired destinations protect the exact live set; old sources stay recoverable |
| Recovery | Rebuild maps from the updated committed maps plus surviving ROB prefix, then derive free storage from current ownership |
| Checkpoint terminology | There is no checkpoint stack or historical free-list snapshot; the original allocation-log obligation applies to the implemented live-set reconstruction |
| Delayed replies | Full nonzero 64-bit lifetime identities reject stale responses after physical-index/ROB-slot reuse |
| Token exhaustion/reset | Token exhaustion is asserted, not wrapped; reset is a joint cold reset that cancels old external jobs |
| Optional optimizations | Early release, late allocation, move aliases, predicted wakeup, banked PRFs and operand collectors are disabled extensions |

These policy statements retain the original supported-interface exclusions. They do not turn an enabled feature into an excluded bin or replace required formal evidence with simulation.

## Observed tiny-PRF pressure

Each run retains an eight-entry ROB and independently checks every free/owned bit, physical source, committed/speculative mapping and ordered architectural result. Exhaustion counts are cycles with zero free locations, not distinct tests. Both leak lineages require a prebranch-owned location to be freed by an older commit, reused after the branch and reclaimed by recovery. The complete source-bound commands, raw logs and receipts remain in `backlog/`.

| PRFs per namespace | Seed | Checks | Integer exhaustion cycles | FP exhaustion cycles | Old sources | Exact leak lineages | Late index reuse |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 36 | 1 | 1379530 | 2396 | 735 | 335 | 2 | 5 |
| 36 | 42 | 1459324 | 2179 | 1493 | 356 | 2 | 5 |
| 36 | 257 | 1384228 | 2345 | 853 | 346 | 2 | 4 |
| 33 | 1 | 1802506 | 6324 | 3362 | 322 | 2 | 14 |
| 33 | 42 | 1818607 | 6385 | 3523 | 320 | 2 | 15 |
| 33 | 257 | 1802329 | 6276 | 3358 | 301 | 2 | 15 |

## Mandatory evidence and same-edge interactions

All twelve original V rows remain exact. The prior archives retain 2,700 finite backend cells, 3,630 real execution-output retention cells and twelve real copy cases; the recovery archive has 36,814 backend cells and 24 actual core/L2 cells. These are separate test domains with separate observers; their totals are not a percentage of correctness.

V003 crosses namespace, exact free counts, retirement count, concurrent completion and offered dispatch width. V005/V006 add updated committed state, older release, postbranch reuse and redirect. V007 preserves nested surviving writers. The final G008 prerequisite must prove the actual same-step transition priorities and all stated reduced obligations under arbitrary service delay; finite delay representatives cannot substitute for that proof.

The full inherited/native campaign contains 56 declared runs and all 57 ordinary native covergroup bins. G003 requires the exact `CPU10_LIFETIME` and `CPU10_RECOVERY_LEAK` observer failures, excluded from positive coverage. They test the observers, and are not described as RTL mutations. G005 separately retains an actual serial-head RTL defect with its exact `B4_SERIAL` rejection and identical unchanged-source repair replay.

## Controlled measurements

Each pair runs the same instruction bytes and checks identical retirement records, final integer/FP state and byte memory with equal memory latency. The control admits one live instruction; it is a concurrency ablation within CPU10, not a measured CPU9 comparison. Times are simulated cycles, not physical clock frequency or application throughput.

| Workload | Retirements | Concurrent cycles | Serial cycles | Concurrent occupancy | PRF-empty cycles | Allocation stalls |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 0 | 88 | 855 | 1216 | 4 | 717 | 619 |
| 1 | 180 | 1010 | 1420 | 4 | 515 | 428 |
| 2 | 91 | 355 | 500 | 5 | 0 | 0 |
| 3 | 167 | 1462 | 2063 | 5 | 1120 | 961 |
| 4 | 106 | 541 | 922 | 8 | 327 | 264 |

Workloads are versions, physical-register pressure, FP versions, serialized memory and compressed fetch. The pressure fixture reaches zero free integer registers while only four of eight ROB entries are occupied. This is the intended new resource limit, not a test that merely fills the ROB. PRF-empty and stall cycles are separate measurements.

## Completion and reproduction

```sh
python3 tools/cpu10-backlog7-graduation.py prepare-check
python3 tools/cpu10-backlog7-graduation.py record
python3 tools/cpu10-backlog7-graduation.py check
python3 tools/cpu10-backlog7-graduation.py self-test
```

`prepare-check` only revalidates the earlier simulation/assessment preparation. `record` fails until the complete formal/OS prerequisites and annotated actual witness validate, and writes a proposal without changing the requirements ledger. `check` additionally requires the exact final proposal to be registered. The final scope is reduced formal qualification with explicit fair-service progress assumptions and the declared configured external boot. It is not unrestricted ISA/geometry certification or CDC/RDC, PPA or silicon signoff.
