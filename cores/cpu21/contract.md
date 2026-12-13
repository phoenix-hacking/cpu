# CPU21 controller and processor contract

## Controller and execution profiles

[The controller](rtl/cpu21_core.sv) accepts one decoupled byte request and returns one decoupled completion. [The system](rtl/cpu21_system.sv) connects the same controller to 32 local SMT2 processors. Both run on one rising-edge clock. The physical interface is an abstract, always-accepting command bus per enabled channel. The testbench models devices. There is no electrical PHY, external memory clock, EDAC, device discovery, or timing claim about a commercial part.

The processor sources come from the published CPU18 tile at revision `381fe56`. CPU21 carries its own copies and widens the tile selector from three to five bits through the `mhartid` CSR. Each hart number is twice its tile number plus the thread bit. [The system list](system.f) has no other stage dependencies. The coherent and Linux profiles below use [separate local source lists](verification/wave3/Makefile). Each build stays inside CPU21.

## Request and completion

| Field | Meaning |
|---|---|
| Address | Physical byte address in `0x80000000` through `0x80ffffff`, inclusive |
| Length | 1 through 16 bytes. The entire transfer must be in range. |
| Payload | Little endian. Byte zero is the byte at the requested address. Bit k of the write mask selects byte k within the length. Reads ignore the mask. |
| Key | Domain (2 bits), hart (6), epoch (16), generation (16), transaction (8) |
| Response | Complete key, error bit and right-justified read bytes. Unused bytes, write responses and error data are zero. |

Hold valid and payload through a ready handshake. The [request queue](rtl/cpu21_rwq.sv) reserves one slot through response consumption. A live duplicate key or full queue applies backpressure. Bad lengths, bad ranges and stale epochs produce exactly one error response without a column command. Epoch and address validation precede the first fragment. There is no request merging.

A pairwise age matrix orders live entries without wrapping ticket comparisons. Overlapping byte ranges wait for older operations to finish all fragments. This includes read/read pairs and masked-out bytes. Unrelated work can pass. Each slot offers its next fragment, bounded by the next eight-byte boundary. A 16-byte request starting at offset seven uses 1, 8 and 7 bytes. Only one fragment per slot is outstanding. A write takes effect on its command edge. A read launched at edge T supplies data for capture at T+1 on that channel. The model returns a full aligned eight-byte word. The queue shifts, masks and reassembles by slot. A completed response stays stable through any stall. The single response register has a selection bubble after a transfer.

## Geometry and configuration

Cold reset samples the configuration. The supported profile requires `trcd=4`, `interval=128` and `banks=8`. Hashing requires both channels. Inconsistent profiles raise `cfg_error_o` and prevent admission and command issue. Changing pins after reset has no effect. Inputs are unsigned counts of controller ticks. There is no external time-unit conversion, SPD configuration or programmable rank geometry. Of the 25 exposed bits, three valid mapping choices and eight independent policy settings yield 24 valid encodings. The all-ones timing encodings are unsupported. Select four or eight shared queue entries, one or two channels, open or closed page, and optional bounded-age arbitration.

For the 24-bit byte offset A, the [address mapper](rtl/cpu21_addr_map.sv) uses the following fields. Each channel has two ranks. Each rank has eight banks in two groups selected by bank parity.

| Coordinate | A bits |
|---|---|
| Byte and column | Byte 2:0, column formed from 8:5 followed by bit 3 |
| Bank and rank | Bank 11:9, rank 12 |
| Dual channel | Bit 4, optionally XOR bit 13. Row is 23:13. |
| Single channel | Channel zero. Row is bit 4 followed by 23:13. |

Capacity stays fixed at 16 MiB. Changing channel count changes peak transfer opportunities and the number of rows per bank. Firmware can describe a uniform region using the above mapping. The system profile reserves the first 4 KiB for immutable instructions and routes data in the remaining bytes through DRAM.

## Timing and policy

All values below are minimum rising-edge separations except the maximum refresh interval. One command can issue per channel per tick. Each READ or WRITE transfers one eight-byte word.

| Constraint | Ticks |
|---|---|
| ACT to READ/WRITE, PRE to ACT/REF, ACT to PRE | 4, 4, 9 |
| READ to PRE, WRITE to PRE | 3, 6 |
| ACT to ACT within a rank | 2 across groups and 4 within a group |
| Four-activate window | At most four ACTs per rank in any 12 consecutive ticks |
| Column commands | 2 across groups, 3 in the same rank and group, at least 3 across ranks |
| READ to WRITE, WRITE to READ | 4, 5 on the channel |
| REF exclusion, maximum interval | 12, 128 per rank |

The [timing guard](rtl/cpu21_timing_guard.sv) tracks independent bank and group timers and an 11-edge ACT history. At 96 elapsed ticks, a rank stops accepting demand commands. The [scheduler](rtl/cpu21_cmd_sched.sv) precharges eligible banks, observes tRP and refreshes the rank. Refresh has priority over page closure and normal demand. Both ranks may be due together. No debt or deferral past the maximum is permitted. The 32-tick lead covers up to eight remaining ACT recovery ticks, sixteen precharges, four ticks of precharge recovery and two refresh commands. Service of other eligible ranks can continue while waiting.

A normal decision favors a ready column command, then the preferred direction, then the oldest request. Three visible writes start write preference. Four consecutive writes withdraw the preference when reads compete. This is a preference limit, not a hard limit on consecutive writes if no read is ready. A row with waiting hits is protected until the oldest visible request on that channel ages to 24 ticks. With intervention enabled, it then owns demand issue through its next beat. It can precharge a conflicting row even with hits queued. This deliberately conservative choice can waste opportunities in other banks. The comparison profile disables that override. All four domain values receive the same policy and age threshold. They preserve request identity and carry no priority weights. The directed conflict test requires a read within 60 ticks of acceptance in its isolated pattern. The 2,048-tick watchdog in the traffic suite assumes the tested response stalls and continued clocking. Neither figure is a universal service bound.

## Reset and ownership

Cold reset initializes a fresh experiment with empty queues, epoch zero and zeroed model memory. It is legal only at initialization or between drained trials. A live restart uses `restart_i && restart_ready_o`. Admission stops on that edge. Accepted work drains, including stalled responses. The controller preserves device contents, open rows and refresh timers, increments the epoch and pulses `restarted_o`. It refuses restart at epoch 65535. No old-epoch request can write after the rotation. Consumers must keep accepting outstanding responses.

## Uncached processor profile

The system has one registered request and return reservation per tile, round-robin arbitration with a held choice under backpressure, and a full saved internal owner per tile. The controller key carries the physical hart and low 24 ticket bits. At most one live ticket per tile and synchronous on-chip returns allow the bridge to restore the full local owner. No delayed external packets are admitted. A mismatch raises a fault. Instruction fetches read the supplied ROM. Data reads and writes use eight-byte aligned words and lane strobes. Unsupported operations receive errors. Writes broadcast a replay snoop at admission. The path is uncached and excludes AMOs, LR/SC, independently reset tiles, live processor restart and cache-coherence qualification.

## Coherent processor profile

[The mesh top](rtl/mesh/cpu21_mesh_system.sv) combines CPU21 processors with local adaptations of the CPU19 transport and CPU20 homes from revision `1a9a919`. The grid has four columns and eight rows, five-bit source IDs, four traffic classes and a 32-bit sharer vector per directory entry. Every tile can request service. Nodes 0 through 15 own the 16 interleaved home banks. The 4 KiB page at `0x80001000` has 256 lines of 16 bytes. Bits 7 through 4 select the home, bits 11 through 8 select its tag. Instruction fetches use the 4 KiB ROM at `0x80000000`. Data operations support ordinary reads and writes and the exercised aligned 64-bit atomic add.

The directory serializes a transaction through its grant receipt. A store updates the home mirror and grants the requester a dirty copy. An ownership change checks returned dirty bytes against the mirror. The 16 directory entries at a home persist independently of its four resident data ways. On replacement, [the bank](rtl/mesh/cpu21_mesh_bank.sv) holds the selected victim stable, waits for a dirty writeback to complete, reads the requested line, then installs it. A demand waits through any speculative transaction already in flight. Both prefetches and demand misses reach the same controller. Valid dirty data may remain resident when quiescent.

[The arbiter](rtl/mesh/cpu21_mesh_arb.sv) holds its choice across backpressure. Each home reserves one outstanding return. At this interface the hart field identifies the home, the domain identifies demand fill, prefetch fill or writeback, and the remaining ticket bits identify the transaction. The processor owner remains in the requester bridge. Epoch zero and a finite run before ticket exhaustion are required. No live mesh restart, link retraining or wraparound recovery is claimed. The baseline disables the predictors, SHiP and way partitioning together. The adaptive profile enables all three, so the comparison measures a joint policy change.

## Kernel entry profile

[The boot bridge](rtl/cpu21_boot_bridge.sv) connects one active hart to the controller with a 16 MiB data image and a separate immutable instruction image. It serializes reads, writes and atomic adds. It holds exclusive access during the two transactions of an add. That assumption requires one master. The binary is the existing instrumented 16-hart guest used for early entry. Only the boot hart runs in this test. The stop condition checks arrival in the supervisor probe, before its wait for the other harts. The coherent page above cannot host this guest. The test does not cover secondary startup, the scheduler, userspace or full Linux boot.

## Full coherent memory and 32-hart kernel profile

[G001](graduation/README.md) uses a standalone [94-file list](graduation/rtl.f) for a different operating point. It preserves the 16 SMT2 tiles, 4 × 4 mesh, shared Sv39 translation clusters and 16 homes from CPU20 at `46077ea`. The 64-hart scale test above retains its original 4 KiB coherent data page. The [platform](graduation/rtl/cpu21_smp_platform.sv) with `LARGE=1` decodes data in `0x80000000` through `0x80ffffff`. Instructions come from an immutable copy of the image. This profile excludes self-modifying code, device traffic and coherent instruction refills.

A line contains 16 bytes. Bits 7–4 select a home, and bits 23–8 form the full bank tag. The directory tracks a high tag, sharers and reservations for each of 16 slots per home. A collision invalidates the displaced private copies. On a dirty response, the home compares the departing data with its check copy. The check copy never supplies a miss. All private writes pass through the home, which commits the merged line at grant acceptance. The requester returns a receipt before that home accepts another operation. A failed SC skips the bank and cannot launch speculative work.

Each four-way bank retains its victim through the write acknowledgement and the replacement read. Each home reserves one reply slot, uses a monotonic 24-bit ticket and distinguishes demand, speculative and writeback traffic by domain. Run only before any counter exhausts. The common arbiter feeds the eight-entry controller with two channels, bounded age, open pages and direct or XOR mapping. The bank policy input `adaptive_i` is a static strap. Set it before reset release and hold it through the run, including retraining. Changing it under backpressure can reselect a dirty victim. The controller configuration pins have their own reset sampling rule.

Live retraining freezes new admissions, drains processors, homes, links and DRAM outstanding requests, and rotates the mesh epoch from 19 to 20. It waits for all 16 training acknowledgements. The controller stays active in epoch zero and continues refresh. Memory contents, bank tags and tickets survive. No asynchronous reset, clock crossing, unbounded fairness, ECC or PHY training is modeled.

The [guest pin](graduation/kernel/pinned.json) specifies Linux 6.12.60, the image, firmware, device tree, tools and symbol map. Hold secondary retirement until the leader publishes the spin tables and reaches the arrival counter. Hold each arrived hart until all have arrived. Then allow all to retire while the leader verifies the vector results and publishes release. Require 32 distinct WFI markers and eight quiet cycles. This schedule tests instrumented kernel entry, shared data and inter-hart communication before normal scheduling. It excludes userspace and general Linux operation.
