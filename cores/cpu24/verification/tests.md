# CPU24 executable test map

Run the targets from `cores/cpu24`. `make report` audits the [observations](observations.txt) without launching any simulator. `make replay` executes the workloads again, including both instrumented Linux boots. Build the guest image first as described in the [run guide](../README.md).

| Row | Target and stimulus | What must hold |
|---|---|---|
| V001 | `control`, `litmus` with [full context](../tb/context.S) and [live continuations](../tb/migrate.S) | The mailbox test crosses two directions, eight live-state masks, two VSTART values and four interrupt schedules. A separate real-code test checks 197 committed words per destination. Restart skips element zero. |
| V002 | [control](../tb/cpu24_control_tb.sv) | Enumerate 128 harts. Remove ISA, VLEN, ELEN, S privilege, FLEN, VM mode or vector profile compatibility, try self-transfer and change affinity. No rejected frame can become a restore. |
| V003 | [litmus](../tb/cpu24_litmus_tb.sv), [inherit](../tb/cpu24_inherited_tb.sv), [VM](../tb/cpu21_smp_vm_tb.sv), [scale and kernel](../tb/cpu24_system_tb.sv) | Each AMO ticket is unique. SC retries are allowed and a repeated SC must fail. Fenced SB forbids two zeros. Acquire observes published data. Independent store streams, translation outcomes, page generation and kernel placements must match. |
| V004 | `control` and `litmus` with `+POWER` alone or with `+MIGRATE` | Cross every four-bit resource mask with seven wake offsets. Require drain before isolation and eventual resume after work clears. Combined runs check power requests during active atomic or DMA traffic. |
| V005 | [boundary](../tb/cpu24_boundary_tb.sv), [system-lint](islands.py), [formal](formal/islands.sv) | The scoreboard retains exact FIFO contents across source and sink enables, three endpoint reset orders and one or two entries. Static checks enumerate clocks and reset owners. SAT compares arbitrary payload bits and power sequences. |
| V006 | [matrix](../tb/cpu24_matrix_tb.sv), seeds 24 and 702, TILE 1 and 2 | Check signed dot products on negative extremes, mixed signs, zero and random operands. Sweep all K values and score each written word. The positive extreme of 262,144 needs 20 signed bits and fits in INT32. |
| V007 | `matrix` | Exercise tiny, odd, padded, random and maximum shapes. Reject 16 malformed extent, dimension, format, stride, alignment and alias descriptors per campaign. |
| V008 | `matrix`, [uvm](uvm/cpu24_uvm_top.sv), [native bin check](cross.py) | Read-only aliases succeed, C aliases fail. Stall a head and fill both slots with distinct contexts, then drain or reset. Native bins cross four contexts, two row sizes, two column sizes and four reduction lengths. One fill port excludes simultaneous bank writes. |
| V009 | `matrix`, [protection](../tb/cpu24_dma_tb.sv) | Check read and write page faults, partial progress, four contexts × four pages × two directions under remap, wrong-window rejection, stale lease exclusion, priority and saturation at 65,535. Guest IOMMU integration is deferred. |
| V010 | `matrix` | Inject a fault at every bus operation of a 3 × 3 × 2 command. Sweep pause, abort and reset across every pre-scrub cycle of the deterministic odd case, compare exact visible prefixes, resume and check conservation. |
| V011 | `matrix`, `uvm`, `litmus` | Delay responses by 1–9 cycles, hold results with IRQ masked, enable IRQ before consumption and compare identities. The system test polls coherent output from hart 0. One outstanding DMA excludes response reordering. |
| V012 | [mutations](mutations.py), `matrix`, `pools` | Drop the VLEN test, ignore busy bits, bias each integer MAC, lose abort on simultaneous dequeue or advertise completion during write wait. Require the target diagnostic for every mutation. Compare tile size and core-pool controls. |

## Cross-check on the complete machine

Run `make recovery` for six [integrated fault and retry cases](../tb/cpu24_recovery_tb.sv) covering V003 and V009–V011. Modes 0 and 1 remap an in-flight read or write. Modes 2 and 3 reset or cancel with an accepted store. Modes 4 and 5 relocate the output page while a store is outstanding, with mode 5 forcing a read-only fault and a second permission barrier. Monitor all coherent tickets, visibility, terminal records, post-move controller and generation, delayed interrupts and CPU verification of the finished product.

## Interpreting the archive

The results include measured bins and aggregate checks. In particular, a bin for an entire fault sweep counts the checked offsets. It is separate from the native UVM cross, which has one cell for every tuple. A clean replay also requires the same ordered raw markers. Wall times, temporary directories and compiler output are excluded.

The [origin table](origins.json) preserves the baseline digest for each CPU22-derived RTL source. The independent verification archive in CPU22 is pinned separately. There is no build-time dependency on a sibling core directory.
