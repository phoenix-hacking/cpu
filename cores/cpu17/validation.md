# CPU17 Wave 2 validation

Nine of twelve stage scenarios passed in the [bounded profile](contract.md). The [archived record](verification/results.json) contains 433 observed combinations, source hashes, program summaries, service gaps, UVM cross counts and the first diagnostic for each mutation. The counts measure specific interactions. They do not measure ISA or code coverage. V007, V010, V011 and cumulative graduation G001 remain open.

## Replay

From the repository root, use `make wave2-check CPU=17` to check the saved record, run eleven negative archive tests and audit the evidence links. To rebuild and rerun the campaign, use the following commands.

```sh
make bootstrap
make wave2 CPU=17 JOBS=4
make hardware-check CPU=17
```

The regression uses Verilator 5.054, Accellera UVM 2020.3.2 and fixed replay seeds. It writes a fresh record under `cores/cpu17/obj_dir/results.json`. Run `make control pool vector CPU=17 SEED=17` for the new directed tests alone. For a detached stage, set `VERILATOR` and `UVM_HOME` to absolute tool paths and run `make regress` from the stage folder.

## Integrated workloads

The SV bench constructs an expected trace for each hart, including order, PC, instruction, next PC, privilege, faults, flags, destination register and value. The programs start at the same PC with different instructions and identical initial local IDs. Both read their hart ID, multiply, add single-precision values, set different vector lengths, load, add and store 32-bit elements through the same architectural vector register numbers, then read back VL. One hart takes a branch over illegal instructions. The checker compares every vector store mask and active word and checks the preserved tail. The provider independently checks ticket and local ID sequence, injects bad responses and varies request and commit readiness. The bench reduces the inner transport to 16 tags to force multiple rounds of reuse.

| Seed 17 run | Cycles | Retired h0 / h1 | Fetch grants / issue cycles / instructions retired by sibling during the stall | Rejected responses |
|---|---:|---:|---:|---:|
| Delay hart 0 for 480 cycles | 1,739 | 114 / 114 | 16 / 15 / 18 | 5 |
| Delay hart 1 for 480 cycles | 1,664 | 114 / 114 | 19 / 13 / 16 | 5 |
| Hart 0 only | 1,739 | 114 / 0 | No sibling | 5 |

The delayed cases corrupt the hart, epoch, global ticket, nested owner ID and payload ID individually. In each case the original valid response still has to complete. No arithmetic coissue occurred in these three runs.

A separate 20-iteration loop retired 179 instructions per hart on each of seven seeds. Coissue counts cycles where both harts start arithmetic on different physical ports. In seed order 1, 2, 3, 4, 5, 6 and 17 the counts were 1, 0, 1, 0, 0, 1 and 1. The Wave 1 total was five cycles across the same seeds. With the new arbitration policy it was four. Seed 5 remains in the campaign and no longer coissues. The directed coissue check now uses seed 17. The dedicated saturation test observed 824 such cycles in 1,600. It drives the issue interface directly. Neither experiment establishes a workload speedup. Frontend delivery and stall attribution need measurement before tuning the scheduling policy.

## Full-core control and reset

- **V002 · 144 event pairs.** The [control bench](tb/cpu17_control_tb.sv) runs four ordered trap/interrupt combinations across nine ordered M/S/U privilege pairs and four vector activity masks. Each hart configures PMP and machine CSRs, then uses MRET to enter its target mode. Commit backpressure aligns two independently pending events at different instruction ages. Hart 0 uses a machine timer interrupt and hart 1 an external interrupt. Exceptions come from ECALL or a vector load fault at element 2. Interrupts asserted during vector execution wait for completion. The checker compares both retirement prefixes, cause, fault address, PC, trap target, privilege, status, instruction count, VL and vstart. This sweep enables private speculation and targets M-mode handlers. Delegated supervisor traps are outside the sweep.
- **V008 · 32 policy outcomes.** The [switch sweep](tb/cpu17_switch.svh) crosses old and new SMT mode, a held external request and predictor index reuse in 16 trials. Each rejects mixed-domain SMT and stale epochs before accepting an allowed transition. The checker observes predictor training, old request drainage, predictor clearing, disabled-hart inactivity and execution of replacement code. **A successful switch restarts both contexts.** Software must save any state it wants to keep.
- **V009 · 24 reset combinations.** The [reset bench](tb/cpu17_reset.svh) resets the tile with zero, one or two accepted requests awaiting responses, with and without old responses and all four pending-interrupt masks. Stale fetches carry illegal instructions with matching local IDs and tickets. The fresh replies arrive in reverse order. Both harts must retire WFI at order zero. Individual hart reset is unsupported.

## Component checks

- **V001 · 24 identities.** The [pair bench](tb/cpu17_tb.sv) drives scalar, FP and vector configuration operations. The [UVM subscriber](verification/uvm/cpu17_uvm_top.sv) reconstructs PC and token equality, result class and simultaneous or separate backend return handshakes. It checks captured ownership and agreement with native coverage bins. Simultaneous return can follow staggered execution. The other scenarios use SystemVerilog benches and assertions.
- **V003 · 6 recovery cases.** The [pool bench](tb/cpu17_pool_tb.sv) connects the core's redirect selectors and completion buffers to the allocator. It drives a mispredicted branch result and injects value and load replay requests at the tracker and load queue interfaces for each hart. Branch recovery retains the root. Replay cancels it. The checker verifies sibling retirement, durable writeback, cancellation and immediate reuse of a freed slot on one edge, then rejects a repeated stale result. This test bypasses replay generation inside the predictor and load queue.
- **V004 · 72 admission cases.** An independent set of hart and token owners checks both requesting harts, six credit classes, below/at/above quota and enabled or disabled siblings. It checks conservation through exhaustion and reuse. Shared admission credits last until retirement or squash. Physical queues remain private.
- **V005 · 16 service cases.** Both harts contend at eight arbitration points under the conditions below. The full program runs independently check sibling progress in both stall directions.
- **V006 · 112 vector trials.** Two private vector contexts use one [shared execution cluster](rtl/cpu17_lanes.sv). The [element checker](tb/cpu17_vector_tb.sv) crosses the faulting hart, equal or different register numbers, lane contention, bank contention and fault index 1 through 7. It checks old and partial destinations, masks, signaling NaN flags, restart and stores while both harts have dirty state. Each hart completed 1,568 arithmetic beats. Return stalls occurred 28 and 140 times respectively.
- **V012 · 3 mutations.** Each [mutation](verification/mutations.py) runs in a disposable tree at seed 17. Changing the destination hart, leaking a return credit and forcing fetch priority triggered `CPU17_RESULT_IDENTITY`, `CPU17_CONSERVATION` and `CPU17_BOUNDED_SERVICE` respectively. The checker requires the expected first diagnostic and instance.

## Service assumptions and observed gaps

| Resource | Longest gap h0 / h1 in clocks | Test limit |
|---|---:|---:|
| ALU0 | 5 / 6 | 11 |
| ALU1 | 7 / 4 | 11 |
| MDU | 132 / 132 | 141 |
| FP | 5 / 5 | 11 |
| Memory | 16 / 9 | 34 |
| Fetch admission | 2 / 2 | 2 |
| Vector grant | 2 / 2 | 2 |
| Single returning ROB credit | 2 / 2 | 2 |

The [saturation bench](tb/cpu17_service_tb.sv) allows return acceptance every fourth clock. Its conservative arithmetic limits include two unit turns of at most three clocks for a simple unit or 68 for the iterative multiplier, plus five for deposit and consumer readiness. The memory bound budgets two turns of four clocks to send, nine to receive a reply including a possible collision, and four to drain. Both fetch requests are always eligible. The core-level opportunity bound and credit lifetime are specified in the [contract](contract.md).

The vector requests contend for compute for 800 clocks and for same-bank load deposits for another 800. A separate pool test makes one ROB credit available on each of 24 consecutive clocks. Each hart wins 12 times. These observations depend on finite release and downstream service. They do not prove deadlock freedom for arbitrary resource bundles. Coherent SMP, pressure with runahead, workload speedup, full architectural differential verification, Linux and physical signoff remain outside these results.
