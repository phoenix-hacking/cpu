# CPU18 validation

The [ledger](verification/requirements.json) covers 12 scenarios and the G001 graduation gate for the [finite CPU18 contract](contract.md). The [first two waves](verification/results.json) contribute 2,383 distinct checks. [Wave 3](verification/graduation.json) adds 639. The counts mix directed interactions, runs, coverage bins and deliberate faults. They do not express a percentage of hardware correctness.

## Processor execution

The [system test](tb/cpu18_system_tb.sv) runs a 24-instruction machine-mode program on every hart. Each hart reads its physical ID, writes a unique value, reads the corresponding hart on the adjacent tile (`mhartid XOR 2`), exchanges receipt flags 768 bytes away, then overwrites the first value. The neighboring reader must observe the update before it can stop at WFI. Two siblings write different halves of one line. Each retirement is checked for order, PC, instruction, privilege, destination and expected register or memory effects. The test waits for all harts to halt and the bridge to drain.

| Seed | Home map | Harts | Retirements | Stores | Loads | Grants | Dirty transfers | Invalidations | Cycles |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 18 | Interleaved | 16 | 384 | 48 | 48 | 96 | 24 | 8 | 478 |
| 73 | XOR | 16 | 384 | 48 | 48 | 96 | 24 | 8 | 477 |

## Coherence experiments

[The monitor](tb/cpu18_monitor.sv) derives expected bytes and permissions by absolute address. It independently computes home selection, victim, backing data, probe targets, required responder, key lifetime and the final snoop mask. It compares every published slot with all eight private banks and the LLC on the next cycle. A separate ledger conserves accepted requests across queues, active operations, held responses and retries.

[Directed traffic](tb/cpu18_tb.sv) runs with three and eight active ports and seeds 18 and 73. Both waves execute both maps. The initial ownership and forwarding groups run on the interleaved map. Each Wave 2 map run discards 48 invalid or duplicate returns, observes 108 cycles with all active homes and queues full, and holds responses for 168 cycles. The three-port and eight-port runs reach maximum observed request ages of 31 and 36 cycles respectively.

The table defines the numeric cell indices in the [record](verification/results.json). Read the axes from left to right, with the rightmost axis changing fastest. A cell repeated at several seeds or scales counts once toward the number of distinct cells. Each archived event span gives the scenario number, first index and number of consecutive observations. The validator requires every individual run to contain its complete ordered sequence.

| Scenario | Distinct directed cells | Axes and observation |
|---|---:|---|
| V001 | 1,088 | 8 requesters × 2 home relationships × 2 initial dirty states × 2 halves × 17 masks. Eight single bytes, four aligned pairs, two aligned words, one doubleword and two alternating masks. |
| V003 | 128 | 8 owner/requester/home and route cases × 16 dirty byte positions. Three remote relationships each use both routes. Two same-owner cases check that no transfer occurs. |
| V010 | 1,024 | 2 home maps × 256 lines × 2 halves. Every case forces a same-set collision and checks all eight byte offsets. |
| V002 | 8 | 2 or 3 competing writers × data or ack first × queue or retry. A contender sharing the held reader's port waits for its return reservation. |
| V004 | 8 | Put or competing write first × clean or dirty × background slot empty or occupied. A colliding allocation also waits. |
| V005 | 16 | Early or late last ack × duplicate from either source × stale epoch or generation × last probe withheld or sent. |
| V006 | 12 | GetS, GetM or PutM × same or different line × ack or data held. All active homes and endpoints reach full occupancy before the blocked channel opens. |
| V007 | 8 | 1 or 2 low-ID wraps × delayed ack or data × same or different directory slot. Every other key field is held equal at reuse. |
| V011 | 8 | LLC data drop or full recall × clean or dirty × immediate or delayed service. The next acquisition checks the retained sharer set. |

### Stress and lifetime

Each [stress run](tb/cpu18_stress_tb.sv) starts with one distinct home per agent, then offers 2,048 randomized requests per agent across all six operation classes. The initial wave guarantees simultaneous occupancy even if random requests collide. Backpressure changes independently, with a fully available turn every eight cycles per port. Retry responses are terminal outcomes for individual attempts.

| Agents | Seed | Completed | Granted | Retried | Probes matched by acks | Dirty transfers | Direct | Peak homes | Max age in cycles |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 3 | 18 | 6,147 | 5,904 | 243 | 3,988 | 2,337 | 398 | 3 | 33 |
| 3 | 73 | 6,147 | 5,895 | 252 | 4,034 | 2,419 | 407 | 3 | 34 |
| 8 | 18 | 16,392 | 14,461 | 1,931 | 11,036 | 6,078 | 1,214 | 8 | 62 |
| 8 | 73 | 16,392 | 14,440 | 1,952 | 11,207 | 6,189 | 1,343 | 8 | 66 |

The [single-bank exhaustion test](tb/cpu18_wrap_tb.sv) completes all 262,143 usable serials, sees 65,535 low-ID wraps and checks 32 further cycles with the bank exhausted. This bound applies to the directory in isolation. The integrated processor has additional finite transport limits.

### UVM and negative controls

The [Accellera UVM test](verification/uvm/cpu18_uvm_top.sv) controls home publication stalls, monitors launch, grant and consumption, and checks each full key. It reports 160 completions, 96 writes, all 64 native requester × locality × prior modification × write-size bins, zero errors and zero fatals. Native Verilator counts must equal the independent subscriber counts for every bin.

[Mutation builds](verification/mutations.py) change one RTL expression or behavior at a time in temporary copies. Both scales use seed 18. Each build must compile and stop first at the designated assertion. The unmodified control must complete five operations at each scale.

| Requirement | Injected defect | Required first failure |
|---|---|---|
| V012 | Publish after sending probes without waiting for the last ack | `C18_EARLY_GRANT` |
| V012 | Flip the stored owner bit | `C18_OWNER` |
| V012 | Repeat a dirty completion | `C18_ENDPOINT_TERMINAL` |
| V011 | Discard sharer metadata during a data drop | `C18_SHARERS` |
| V007 | Accept a previous generation with the same low ID | `C18_REPLAY_ACCEPTED` |
| V001 | Omit snoops to prior sharers | `C18_SNOOP_RECIPIENTS` |

## V008 · Ordered memory operations

The [architectural test](verification/wave3/cpu18_arch_tb.sv) executes on all eight SMT2 processors. Hart 0 pairs with hart 1 on the same tile or hart 2 on the next tile. The peer targets the same doubleword, the other half of the line, or the next line. Seed 18 selects interleaving and seed 73 selects XOR. Each run includes acquire on the first RMW, release on the second or a fence between them.

| Evidence | Distinct cells | What must happen |
|---|---:|---|
| Ordered store buffering, load buffering and message passing | 108 | Each of the three families runs across both peers, all three layouts, three ordering modes and two seeds. Swap publishes one and add-zero reads. The four returned values must match one of six orderings preserving both program-order edges. |
| LR/SC programs | 72 | With and without an intervening machine timer interrupt, check trap and MRET, the first SC result and memory effects, then a fresh LR and successful SC. |
| Load replay | 36 | Hold the reader's retirement until the peer publishes. Check the refetch count, retired data and exactly one architectural load. |
| Directory reservation tests | 180 | Both maps, two peers, three layouts, three sizes/positions and five actions covering ordinary operation, explicit clear, replacement LR, stale ack and stale data. A repeated SC must fail. |
| Directory arithmetic summaries | 2 | Each map checks 1,728 cases across 16 harts, nine operations, lower word, upper word or doubleword, both line halves and both sign patterns. The original value and the sibling's subsequent read must match the independent bit-vector model. |

The [directory tests](verification/wave3/cpu18_protocol_tb.sv) also reject six address, width or hart mismatches. Failed SC may not change bytes. These are finite RVWMO tests with explicit preserved edges. They do not enumerate the full relaxed memory model.

### Read a replay trace

Use seed 18, peer 1, mode 0 and layouts 0–2 in the `W18_REPLAY` rows. The test holds hart 1 until the first GetS for address 0 has been accepted. Hart 0 cannot retire its load while hart 1 publishes a swap of 1. A swap at offset 0 forces a second GetS and the load commits 1. A swap at offset 8 still forces a second GetS because both halves share the snoop granule, but the load commits 0. A swap at offset 16 leaves the first fetch usable. In all three cases only one load retires.

## V009 · Coordinated restart

The 78 protocol cases cross two mappings, clean or dirty ownership, seven phases and three late-return modes. The phases are queued, awaiting a probe, awaiting an ack, awaiting dirty data, ready to grant, response stalled and idle. A clean line cannot produce a dirty beat, removing six impossible combinations. The late modes are no packet, a stale ack or stale data. All eight accepted operations per case must complete exactly once.

After the first restart, the test reuses all fields of the former transaction key except the epoch. It stalls the real response, injects the old packet and checks the response counters and final bytes. The second restart must clear a live reservation while retaining a modified line. A separate exhaustion test refuses to wrap the epoch. Two additional system runs request restart while a home is busy. Contended AMOADD.D results must form a contiguous sequence before and after restart, including 16 post-restart increments in epoch 19.

## G001 · Workloads, measurement and proof

The [adapted workload suite](verification/wave3/cpu18_inherited_tb.sv) exercises a CPU18 tile through its private memory provider. The two harts execute SAXPY, pair processing, indexed access, reduction, filtering, reverse traversal and a scalar checksum. Lengths 1, 8 and 19 and two seeds yield 84 checked streams. These runs isolate arithmetic and memory effects. The eight-tile tests separately exercise the coherent path. Repository graduation also validates the preserved CPU17 and earlier evidence. It does not rebuild all historical hardware.

### Directory cost

The [40 measurements](verification/measurements.csv) cross two mappings, 32 or 16 active slots, one or eight issued requests per batch and five access patterns. Each run starts cold and checks all returned values. The following rows use interleaving and 32 slots. The lock workload counts one successful acquisition per round of eight competing swaps plus an unlock. The other workloads count completed operations.

| Workload | Useful work | Cycles, window 1 | Cycles, window 8 | Peak busy homes, window 8 | P99 cycles, window 8 | Dirty transfers, window 8 |
|---|---:|---:|---:|---:|---:|---:|
| Private counters | 256 | 1,024 | 352 | 8 | 10 | 0 |
| Shared reads | 256 | 1,024 | 576 | 1 | 17 | 0 |
| Migrating counter | 256 | 1,534 | 1,086 | 1 | 33 | 255 |
| Different words on shared lines | 256 | 1,532 | 606 | 2 | 18 | 254 |
| Contended lock | 32 | 1,726 | 1,278 | 1 | 33 | 287 |

For private counters, widening the issue window improved useful throughput from 0.250 to 0.727 increments per cycle. At window eight, reducing the available slots from 32 to 16 raised private misses from 32 to 256 and increased execution to 412 cycles. The slot reduction also lowers effective private and LLC capacity. The migrating counter keeps one home busy and costs 3,570 blocked endpoint-cycles even with all eight ports available. The two mappings produce identical totals for these particular address streams.

A miss means the requester lacked a tracked private copy at launch. The traffic estimate counts a request and reply per operation, a probe and ack per invalidated copy, and an extra dirty-data message per transfer. Line bytes count 16 per reply and 16 per dirty transfer. The migrating counter at window eight thus uses 1,277 logical messages and 8,176 line bytes for 256 misses, or 4.99 messages and 31.94 line bytes per miss. These estimates exclude headers and physical transport. The CSV gives raw counters, nearest-rank P99 and worst acceptance-to-completion latency, useful work per cycle and traffic totals.

### Safety and deliberate failures

[Endpoint SAT](verification/wave3/endpoint_formal.sv) checks ten assertions through step 12 using the actual endpoint and package types. A witness at step 7 has a pending request alongside a stalled response. The environment starts at reset, only launches or retries an available head, never launches and retries together, and only finishes active work. The assertions check two-entry conservation, mutual exclusion, accepted payload preservation, launch, completion and stalled reply stability. The proof is bounded to this endpoint and makes no system-wide liveness claim.

Four [additional isolated RTL faults](verification/wave3/faults.py) must fail first at `W18_RETAIN` for lost dirty ownership, `W18_STALE` for ignoring the epoch, `W18_RESET_SC` for preserving a reservation or `W18_VALUE` for subtracting during atomic addition. Run `make wave3 CPU=18` to replay the unmodified control and those failing variants at the archived revision. The negative test runs in a temporary copy and never edits working RTL.

### Linux kernel boundary

A [source-pinned build](verification/kernel/build.sh) uses Linux 6.12.60 with SMP, spinwait startup, 16 harts, Sv39 and vector support. The device tree describes eight cores with two threads each. The [loader](verification/kernel/image.py) pre-zeroes the 16 MiB RAM including BSS. A [test-only patch](verification/kernel/install.py) skips Linux's redundant BSS loop and installs hooks near the beginning of `start_kernel` and at `smp_callin`. This experiment stops before normal scheduler initialization, driver bring-up and user space. It does not establish an unmodified distribution boot.

Each hart runs a 16-instruction M-mode stub, enters Linux at `0x80200000` and takes one expected instruction page fault during high-address relocation. The primary uses the early kernel mapping, supplies secondary stacks and task pointers and releases the other harts through Linux's spinwait path. The [probe](verification/kernel/cpu18_probe.c) enables vector state, loads four 32-bit values, adds the hart ID and stores the result. All 16 harts execute an ordered atomic increment. The primary checks all 64 values before releasing the group to WFI. The [monitor](verification/kernel/cpu18_kernel_tb.sv) checks privilege, entry symbols, unique lottery and arrival tickets, vector execution, completion signatures and fabric drain.

| Home map | Leader | First start_kernel cycle | Stop cycle | Trace records | Grants | Dirty transfers | Invalidations | User records |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Interleaved | 0 | 28,976 | 46,362 | 37,759 | 27,487 | 553 | 2,371 | 0 |
| XOR | 15 | 30,067 | 46,749 | 36,556 | 25,821 | 552 | 2,259 | 0 |

Each boot contributes 16 hart checks. The home mapping and primary change together in these two cases, so the cycle difference cannot be attributed to either factor alone.

## Reproduction and limits

Use Verilator 5.054 and Accellera UVM 2020.3.2. Fresh proof runs require `pyosys==0.71.post40`. For exact comparison use the recorded Debian RISC-V GCC 14.2.0, GNU ld 2.44, DTC 1.7.2 and a Linux build environment with Make, host C tools, flex, bison and bc. The build script verifies the tarball SHA-256. It patches only a temporary extracted tree. The archive contains tool versions, image hashes, entry addresses and event rows.

```sh
make report CPU=18
make hardware-check CPU=18
make wave3 CPU=18 JOBS=4
make kernel-sweep CPU=18 JOBS=4 LINUX_TAR=/path/linux-6.12.60.tar.xz
make qualification CPU=18 JOBS=4 LINUX_TAR=/path/linux-6.12.60.tar.xz
```

Qualification includes the preceding builds, system lint with `LARGE=1`, a fresh comparison with both archives and the inherited checks. Local `make check` validates the source hashes, coverage mappings, boot events and measurement export. It includes [19 prior corruption tests](verification/test_archive.py) and [21 more for Wave 3](verification/wave3/test_record.py). The Wave 2 record preserves the status at that boundary. The [graduation record](verification/graduation.json) covers the remaining obligations. This is single-clock, finite RTL evidence. Timing, physical implementation, CDC/RDC signoff and exhaustive verification remain outside its scope.
