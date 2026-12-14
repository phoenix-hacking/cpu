# CPU10 backlog3: recovery, queues and ownership

The unchanged production backend runs finite, explicitly enumerated products against an independent accepted-program ledger. Each marker is emitted only after the cell's checks and surviving-work drain. The Python gate reconstructs the expected set independently and requires every cell exactly once. Opaque tagged FU responses isolate scheduling/ownership; they do not claim simultaneous physical MDU execution or FP numerical equivalence.

| Original requirement | Observed product cells |
|---|---:|
| CPU10-V005 | 216 |
| CPU10-V006 | 72 |
| CPU10-V007 | 1,768 |
| CPU10-V008 | 34,560 |
| CPU10-V009 | 72 |
| CPU10-V012 | 126 |

Total: **36,814 backend cells**. The [production-core supplement](core/README.md) additionally executes 24 actual core/L2 cells, with an independent RV64 interpreter, byte memory, U/S/M transitions, actual nonzero FP flags, pending younger stores and dirty-cache cold reset.

## What the products establish

The fault matrix crosses predecoded, FU-discovered and serial-service fault metadata with U/S/M origin, 0–3 older owners, every older completed-hole pattern, both younger integer/FP completion bits, absent/pending younger store and all 32 FP-flag patterns as an independent axis. It checks cause, tval, PC/order, destination suppression, all architectural registers and killed FP flags. The bench also checks that every flag pattern was actually accepted on a younger FP result; merely preparing flags on an incomplete operation does not satisfy this witness. Synthetic FU faults exercise the backend fault-carrying interface; they are not claims that ordinary FP exceptions trap. Actual misaligned-load cause discovery, CSR flag updates and store suppression are checked by the separate production-core programs.

CPU8/9 queue products exercise empty, one and full eight-entry occupancy at every physical head position. At full occupancy every one of the 256 completion-hole masks is tested. Each crosses zero/one/two offered dispatches, stalled/enabled commitment and ordinary/faulting last-hole completion when a hole exists. The scoreboard checks accepted/retired/killed conservation, exact full-queue rejection, result identity and precise ordered fault recovery. A just-accepted completion cannot retire in the same edge.

Stale-response products use both ALU ports, MDU and FP, exact circular-slot reuse after 0/1/2 full intervening laps, waits 0/1/8 and unopposed/blocked result return. CPU10 also reuses the exact physical index and checks the new owner's busy bit and independent free set. A younger serial operation cannot launch before its older branch retires; therefore an issued younger serial result to squash is structurally impossible under this contract. Monotonic 64-bit token exhaustion is asserted by RTL rather than permitted to wrap; finite products exercise repeated slot reuse, not a fabricated 2^64 wrap.

CPU9/10 nested recovery enumerates depths 1–4, every resolution permutation, both namespaces, every writer-completion mask and prior queue reuse. Every speculative map is compared after each edge with the independently youngest surviving writer; CPU10 additionally checks every physical location's ownership. There are no checkpoint slots in these implementations: live-order reconstruction is the supported recovery mechanism. CPU10's separate product crosses 0–2 older commits, depth/age, both namespaces and coincident allocation offers; another reproduces prebranch allocation, older commit release, postbranch reuse and subsequent kill, including exact physical-index reclamation.

CPU8 scheduling crosses all 31 nonempty available-port sets, all older/younger execution classes and both source-readiness bits, while five further younger operations keep the queue full. The source scoreboard prevents premature issue; held offers remain stable; bounded oldest service and legal asymmetric port assignment are checked after the explicitly controlled operand/grant release. This is finite grant-history qualification, not unbounded fairness proof.

Reset products cross namespaces, one/two/four live versions, held operands/issued work/presented results/completed results/commit-dispatch coincidence, and 1/2/7 reset cycles. An old result may be presented only for the issued or partially completed phases; impossible response combinations are excluded. CPU10 reaches zero free registers. The backend and external job ledger reset on the same edge, permitting token reuse only after cancellation of all old jobs. Actual production execution-unit and dirty-cache reset are covered by the core supplement. Warm reset is outside the architecture contract.

## Reproduce and check

```sh
python3 tools/cpu08-10-backlog3.py run --cpu 10 --verilator /path/to/verilator
python3 tools/cpu08-10-backlog3-core.py run --cpu 10 --verilator /path/to/verilator
python3 tools/cpu08-10-backlog3.py check --cpu 10
python3 tools/cpu08-10-backlog3-core.py check --cpu 10
```

All builds retain complete ordered commands, source/configuration fingerprints, raw compiler logs and binary hashes. All runs bind exact binary identity, command, outcome and raw log. Archive checks need only committed files and Python. Fault, stale-token, reset-state and (CPU10) physical-free-set observation controls must fail at their specified checker before a counted cell. They are checker controls, not claims of discovered production RTL defects. Separate corruption tests re-sign damaged logs before testing parser rejection.

These records do not close full inherited regression, whole-stage mandatory-scenario/graduation gates, ISA certification, external firmware/OS, unbounded formal progress or physical signoff. Original requirement wording and all other open rows remain intact.
