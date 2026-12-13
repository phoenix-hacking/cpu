# CPU23 finite qualification

The [implementation profile](contract.md) passed the 12 stage scenarios and G001. The [archive](verification/results.json) contains the filtered simulator and proof outputs, tool versions, checks and input hashes. [Replay instructions](wave-plan.md) cover the complete run. These are cycle-accurate RTL experiments for the declared profile. There is no exhaustive ISA, information-flow, CDC, physical timing or tapeout claim.

## What ran on the processors

| Configuration | Cycles | Retirement records | Fabric grants | Page-table reads | Placement checks |
|---|---:|---:|---:|---:|---:|
| HS Linux, leader 0 | 268,737 | 26,628 | 3,940 | 1,493 | 24 |
| HS Linux, leader 7 | 269,391 | 26,616 | 3,943 | 1,499 | 24 |
| VS Linux, firmware launch | 274,454 | 26,376 | 5,252 | 2,943 | 24 |
| VS Linux, firmware launch with DMA driver | 276,663 | 26,472 | 5,441 | 3,103 | 24 |
| HS Linux launches VS Linux with DMA driver | 329,403 | 28,179 | 7,810 | 4,691 | 24 |

The simple VS run took 5,717 more cycles than the same-leader HS run (2.13%) and issued 1.97 times the page-table reads. The comparison includes different entry firmware, deliberate exits and scheduling effects. It is specific to this instrumented early boot. Neither the paired run nor the driver path is a pure virtualization overhead benchmark.

### Trace of the paired run

| Cycle or interval | Observation | What the checker established |
|---|---|---|
| 39,305 | Host hart 0 reaches Linux `start_kernel` | HS kernel entered with Sv39 active |
| 40,226 | Linux monitor executes SRET | Guest entry follows the host probe |
| Before VS Linux | Guest access to 0x80a00000 faults, BASE call exits | Load guest-page fault 21 carries the denied address. The host resumes and services SBI |
| 83,401 | Guest hart 0 reaches Linux `start_kernel` | The same virtual kernel entry runs from a distinct image |
| During the kernel probe | VS calls the host, rings the device and verifies coherent completion | 983 cycles from ECALL to guest resumption. The overlapping interval from doorbell to IOFENCE completion took 442 cycles. Six I/O PTE reads and two commands |
| 303,821–306,120 | Seven secondaries enter `smp_callin` | Each secondary visited its own guest bootstrap and passed its fault and SBI checks |
| 329,403 | All eight harts parked and queues drained | Three host returns on the leader, eight denied references, 24 placements, vector outputs and atomic rendezvous verified |

The guest driver checks both the returned payload and completion word. The HS control path uses an experimental call and a fixed device model. Host and guest run early Linux kernel code with the CPU23 monitor and probe overlays. No user process or upstream KVM module is required. The initial paired test caught the host VS-enable bug described in the [failure replay](wave-plan.md).

## Verification map

| Scenario | Executed checker and result |
|---|---|
| V001 | [MMU](tb/cpu23_mmu_tb.sv) ran 7,943 requests per entry-count/seed pair. Each run hit all 294 legal combinations of Bare and three leaf sizes at each stage, permission outcomes, fetch/read/write and U/S access. Bare has no permission-denial bin. Sparse test tables remap VS PTE reads independently. |
| V002 | Each MMU profile checked 45 level-specific faults, including 27 implicit G faults. [CSR checks](tb/cpu23_trap_tb.sv) separately exercised 36 privilege and delegation cases, six VS, 18 HS and 12 M. The fault and routing matrices are factored at the cause interface. The paired run verifies the integrated denial path. |
| V003 | Eight reuse cases per profile crossed ASID or VMID, increment or wrap, and global or private VS entries. Each required a warm hit, changed identity miss, then an invalidated reuse miss. |
| V004 | All 15 dependent reads in a full walk were fenced before, on and after their response edge, 45 cases per profile. Both host fences conservatively flush the local cache. Every subsequent access had to return the remapped address. |
| V005 | [I/O races](tb/io_races.svh) crossed four command variants with wrap, full and completion delay while a translated DMA was outstanding, 32 cases per seed. Native UVM ran 256 transactions and 33 commands. All eight DID × two direction bins received 16 samples. |
| V006 | [Revocation](tb/cpu23_io_tb.sv) crossed read/write, hot/cold and held transfer/response. Every case kept a second offer unaccepted across the old transfer, observed the fence, reassigned the page and required rejection without a late beat. |
| V007 | Sixteen device/process, cold/warm, malformed/invalid and full/non-full fault-ring combinations per seed. The checker verifies the saved context and record before repair. Each I/O seed saw 184 outcomes including reset cancellations and 92 denials. |
| V008 | [Interrupt files](tb/cpu23_aia_tb.sv) exercised each of 16 harts/files with enabled and masked pending state, stale MSI, rebind coincidence and a new owner. The [device integration](tb/cpu23_device_tb.sv) observed four cycles from MSI launch to VS interrupt retirement, checked the guest's data and claimed the interrupt. |
| V009 | 298 AIA checks including 20 combinations of five source modes, two priority positions and coincident or prior claim. The checker reads target, enable and pending state and checks all IRQ outputs. |
| V010 | [Pressure](tb/cpu23_tb.sv) completed 128 nested requests, 128 faulting DMAs, 128 MSI claims and 112 commands in 4,737 cycles. Seven FQ records survived overflow. Ten samples had both rings full with live interrupt, CPU and stalled DMA response activity. Liveness is conditional on the bench's finite bursts and downstream service. |
| V011 | Four cold reset points per seed, reset during a CPU PTE read, interrupt rebind and a global platform reset with a granted DMA walk, queued command and masked pending MSI. Both direct device runs finished in 1,542 post-reset cycles, with 16 I/O reads and two writes. |
| V012 | Five deliberate failures were detected by their named checkers. The [mutations](verification/mutations.py) removed G permission checks, lost a VMID, advanced before a completion store and predicted the wrong FQCSR side effect. The [native UVM negative](verification/ral_negative.py) omitted CQCSR W1C prediction. The clean UVM run had zero errors and fatals. Its 14 warnings concern disabled DPI and reads of intentionally volatile register fields. |

Seeds were 23 and 2718 for two- and eight-entry MMUs, and 23, 71, 2718 and 8191 for DMA. All interactions above are bounded to the [contract](contract.md). The archive counts 55 aggregate checks, distinct from individual SV bin and transaction counts. Deleting any of its 15 transcript families must fail validation.

## Controlled comparisons

* On eight pages cycled eight times, the two-entry cache had zero hits and required 960 PTE reads. The eight-entry cache had 56 hits and 120 reads. With seed 23 that reduced the sweep from 4,606 to 856 cycles.
* Sixteen cold requests took 240 reads with 4 KiB leaves and 80 reads with 1 GiB leaves. The backing of VS page tables stayed at 4 KiB.
* Under fixed one-cycle memory service, three invalidations fenced individually took 27 cycles. A single final fence reduced that to 17 cycles. Under randomized stalls, four cold transfer launches per seed took 240–256 cycles in total. Four hot launches took 20. The held-write revoke took 25–28 cycles.

## Inherited and structural checks

The 64-tile synthesis view elaborated with 553 bounded loops. The [combinational SAT harness](verification/formal/boundary.sv) checked routing and command side effects for arbitrary inputs. The local directory proof reached a four-reader witness by step 11 and proved its assertions to depth 13 for widths 4 and 16. Both deliberately broken return conditions produced counterexamples. This proof is local to the directory.

The local SMT workload ran 21 pairs on each of two seeds. Three inherited VM seeds each completed 506 queries and canceled 34. The eight-hart ordering litmus ran 446 retirements, 45 AMOs, 29 retries and eight messages. The 128-hart system completed 1,408 retirements and 384 grants in 3,007 cycles. Live migration took 9,500 cycles, with 256 grants before the move and 128 after. Only the eight-hart configuration ran Linux.

The graduation check also validates upstream archived evidence through CPU22. The inherited workloads above ran on the local CPU23 design. Earlier stages' complete simulation campaigns were not rerun. The [origin record](verification/origins.json) identifies the actual baseline for later synchronization.
