# CPU17 Wave 1 validation

The static configuration passes four bounded requirements. Eight stage rows and the cumulative graduation requirement remain open. The [result record](verification/results.json) includes source hashes, the exact program summaries, measured interaction counts, native UVM cross counts, grant gaps and first fatal diagnostics for the negative runs. Run the commands below from the repository root.

```sh
make bootstrap
make test CPU=17 SEED=17
make unit-test CPU=17 SEED=17
make service CPU=17 SEED=17
make uvm CPU=17 SEED=17
make rtl-mutation CPU=17
make regress CPU=17 JOBS=4
make report CPU=17
```

The regression uses Verilator 5.054, the repository's Accellera UVM 2020.3.2 setup and fixed replay seeds. It writes a fresh record under `cores/cpu17/obj_dir/results.json`. The report command rechecks the archived evidence without simulation, including seven negative archive tests. To run from a detached stage folder, set `VERILATOR` and `UVM_HOME` to absolute tool paths and run `make regress`. The stage only needs its own HDL and verification files.

## Integrated workloads

The SV bench constructs an expected trace for each hart, including order, PC, instruction, next PC, privilege, faults, flags, destination register and value. The programs start at the same PC with different instructions and identical initial local IDs. Both read their hart ID, multiply, add single-precision values, set different vector lengths, load, add and store 32-bit elements through the same architectural vector register numbers, then read back VL. One hart takes a branch over illegal instructions. The checker compares every vector store mask and active word and checks the preserved tail. The provider independently checks ticket and local ID sequence, injects bad responses and varies request and commit readiness. The bench reduces the inner transport to 16 tags to force multiple rounds of reuse.

| Seed 17 run | Cycles | Retired h0 / h1 | Fetch grants / issue cycles / instructions retired by sibling during the stall | Rejected responses |
|---|---:|---:|---:|---:|
| Delay hart 0 for 480 cycles | 1,739 | 114 / 114 | 17 / 15 / 20 | 5 |
| Delay hart 1 for 480 cycles | 1,652 | 114 / 114 | 19 / 13 / 16 | 5 |
| Hart 0 only | 1,739 | 114 / 0 | No sibling | 5 |

The delayed cases corrupt the hart, epoch, global ticket, nested owner ID and payload ID individually. In each case the original valid response still has to complete. No arithmetic coissue occurred in these three runs.

A separate 20-iteration loop retired 179 instructions per hart on each of seven seeds. Coissue counts cycles where both harts start arithmetic on different physical ports. In seed order 1, 2, 3, 4, 5, 6 and 17 the counts were 0, 0, 1, 0, 4, 0 and 0. This demonstrates occasional overlap in full programs. The dedicated saturation test observed 824 such cycles in 1,600. It drives the issue interface directly. Neither experiment establishes a workload speedup. Frontend delivery and stall attribution need measurement before tuning the scheduling policy.

## Requirement evidence

| Row | Measured combinations | Checks and limits |
|---|---:|---|
| V001 | 24 | The [pair bench](tb/cpu17_tb.sv) uses the shared integer and FP units and private vector configuration operations. The [UVM subscriber](verification/uvm/cpu17_uvm_top.sv) reconstructs PC equality, token equality, class and same-cycle versus separate backend result handshakes. It compares ownership against captured requests. Native cross counts must agree. Completion is measured at the return banks. An FP pair can be accepted together after staggered execution. The [program bench](tb/cpu17_program_tb.sv) checks actual retirement and memory. |
| V005 | 12 | Both harts continuously request each of six arbiters with finite credit release in the [service bench](tb/cpu17_service_tb.sv). The same round-robin assertion runs on all instances. The integrated programs independently exercise both blocked-hart directions. |
| V009 | 24 | [Whole-tile reset](tb/cpu17_reset.svh) at 0, 1 or 2 accepted external requests awaiting responses, with and without replay and all four pending-interrupt target masks. Old fetches with matching ticket and local ID carry illegal instructions. The new replies arrive in reverse order and both harts must retire WFI at order zero. Individual context reset is unsupported. Pending interrupt levels are masked at reset. Trap delivery remains V002. |
| V012 | 3 | Each [mutation](verification/mutations.py) is compiled in a separate disposable tree at seed 17. Swapping the destination hart, leaking a return credit and fixing priority must respectively trip CPU17_RESULT_IDENTITY, CPU17_CONSERVATION and CPU17_BOUNDED_SERVICE in the expected instance. Build errors, timeouts and unrelated failures are rejected. |

The 63 cells above apply only to these requirements. They are not overall code or ISA coverage. Arbitration bounds are conditional safety checks in simulation. No formal proof, full two-hart architectural differential, coherent SMP, Linux boot, synthesis timing or physical signoff is claimed.

## Service assumptions and observed gaps

| Resource | Longest gap h0 / h1 in clocks | Test limit |
|---|---:|---:|
| ALU0 | 5 / 6 | 11 |
| ALU1 | 7 / 4 | 11 |
| MDU | 132 / 132 | 141 |
| FP | 5 / 5 | 11 |
| Memory | 16 / 9 | 34 |
| Fetch admission | 2 / 2 | 2 |

The saturation bench allows return acceptance every fourth clock. Its conservative arithmetic limits include two unit turns of at most three clocks for a simple unit or 68 for the iterative multiplier, plus five for deposit and consumer readiness. The memory bound budgets two turns of four clocks to send, nine to receive a reply including a possible collision, and four to drain. Both fetch requests are always eligible. The core-level opportunity bound and credit lifetime are specified in the [contract](contract.md).
