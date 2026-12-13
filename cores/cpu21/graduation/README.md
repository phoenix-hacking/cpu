# CPU21 full-memory integration

The [CPU20 origin inventory](upstream.json) identifies the 87 inherited RTL inputs and the two archives used for comparison. The [CPU21 platform](rtl/cpu21_smp_platform.sv) adds six controller files and a memory arbiter. The entire build is local. Only the repository comparison needs the CPU20 folder.

The main design question is whether a useful prefetch still saves time once it must compete with demand reads, dirty victims and refresh. The original one-cycle backing array hid this cost. A [bank](rtl/cpu21_smp_full_bank.sv) now has one outstanding memory operation and must hold the selected line until its matching response. A miss with a dirty victim consumes two controller transactions. A speculative installation must obey the same rule.

## Follow one address

[The mixed program](tb/mixed.svh) runs with ASID 15 and 32 different roots. Each hart reads 16 lines on a 2 MiB mapping and then eight lines from each of four private 4 KiB pages. The following zero-based retirement orders are for hart 0.

| Order | Operation | What the checker expects |
|---|---|---|
| 19 | Load from `0x40000000` with root `0x80010000` | The address translates to `0x80200000` and returns `0x2020123480200000` |
| 35 | Store `0x20004801` to `0x80011000` | The replacement PTE points to a table at `0x80012000` |
| 36 | Execute SFENCE.VMA | The original leaf cannot service the next load |
| 37 | Load from `0x40000000` again | The address translates to `0x80c00000` and returns `0x2020123480c00000` |

Both reads have the same low tag and home. The [bank test](tb/cpu21_bank_tb.sv) isolates that hazard by writing 16 aliased pages, stalling requests for 196 clocks in total, reading the pages back and injecting a wrong reply key. A [truncated-tag variant](mutate.py) must report `B21_ALIAS`. A second variant advances to refill before acknowledgement and must report `B21_EARLY`. The repaired RTL must return all 16 dirty victims to memory before the bad reply test.

## Controlled comparison

Each row retires 2,624 instructions with 1,536 checked data loads, 128 setup loads and 32 PTE writes. Capacity stays at 16 banks × 4 ways × 16 bytes. The baseline uses unpartitioned SRRIP. Adaptive mode adds signature insertion, two ways per SMT group and four prefetch sources together. Compare policies within each pair. Compare placement using the first two pairs. The third pair also changes mapping and injects a live retrain, so its timing difference cannot be assigned to either change alone.

| Data homes | Mapping and restart | Policy | Demand reads | Prefetches serviced | Writebacks | Total DRAM | Read p50 / p95 / p99 | End tick |
|---|---|---|---:|---:|---:|---:|---|---:|
| 4 | Direct | Baseline | 1,982 | 0 | 32 | 2,014 | 79 / 438 / 1,030 | 41,419 |
| 4 | Direct | Adaptive | 1,860 | 234 | 31 | 2,125 | 82 / 437 / 1,020 | 41,495 |
| 16 | Direct | Baseline | 2,015 | 0 | 32 | 2,047 | 53 / 132 / 424 | 26,313 |
| 16 | Direct | Adaptive | 1,050 | 1,110 | 31 | 2,191 | 41 / 125 / 367 | 26,155 |
| 16 | XOR and retrain | Baseline | 2,027 | 0 | 32 | 2,059 | 53 / 120 / 309 | 27,914 |
| 16 | XOR and retrain | Adaptive | 982 | 1,234 | 31 | 2,247 | 38 / 125 / 698 | 27,445 |

The strongest improvement came from spreading traffic. At fixed baseline policy the direct-map program finished 36.5% sooner with 16 data homes. In the XOR pair, adaptive mode cut demand reads by 51.6% but increased total transactions by 9.1% and raised p99 from 309 to 698 ticks. The program finished 1.7% sooner. The read interval runs from a mesh READ injection to its delivered grant. Page walks are tracked separately. Retraining began during outstanding traffic and completed at ticks 5,618 and 5,003 respectively. The walk counts were 404 and 412, compared with 384 for each direct run.

## Evidence and limits

- [The independent monitor](tb/dram.svh) tracks the complete key per home, reconstructs the byte address from each command, and requires exactly two 64-bit column transfers per transaction. Only write commands update the device image. A separate grant-order image checks the prior word, untouched bytes and evicted contents. Tests of updated bytes and operation results use program, AMO and UVM scoreboards.
- [Failed store-conditional](tb/cpu21_smp_sc_tb.sv) reproduces a race found during integration. After a read queues a speculative fill, a failed SC can occupy the home without taking the bank. The freed bank used to launch the fill while the failed grant was still blocked. Gate service on the incoming failed handshake and wait for the receipt. Both tags and both stall durations now resume exactly once. Restoring the old condition must trigger `G21_SC_OVERLAP`.
- [Translation](tb/cpu21_smp_vm_tb.sv) exercises 290 cells per seed, 540 queries, 506 completions and 34 kills. Removing generation comparison must fail with `VM_REVOKED_READ`. [The pointer test](tb/cpu21_smp_pointer_tb.sv) uses a single-cycle unit fixture for 16 pointer and 32 policy cases. [The claim test](tb/cpu21_smp_claim_tb.sv) holds unaccepted offers on the bus. Acting on those offers must raise `G21_PHANTOM_CLAIM`.
- [The SMT2 program test](tb/cpu21_smp_inherited_tb.sv) checks seven inherited kernels at lengths 1, 8 and 19 on both threads for seeds 1 and 42. [Peer exchange and load tests](tb/cpu21_smp_load_tb.sv) use the real 32-hart machine. Each peer run delivered 990 packets and checked 224 grants. Each of the 13 load profiles completed 128 atomic additions. At gap one, distributed and single-home traffic took 711 and 7,136 ticks. Single-home pressure reached 16 outstanding operations, all four queue positions and a p99 of 2,139 ticks.
- [Pressure](tb/cpu21_smp_pressure_tb.sv) exercises nine AMO functions on three lanes, two successful and six failed store-conditionals and 768 stressed requests for each of seeds 19 and 73. All eight message classes stalled under joint pressure. Worst observed service took 2,671 and 2,513 cycles. The test watchdog is 8,192 cycles.
- [Link recovery](tb/cpu21_smp_restart_tb.sv) rejects 18,432 stale flits and 18,432 stale credits across 2,304 rotations. The [retrain proof](tb/prove.py) checks ten assertions to step 12, a witness at seven and two guard mutations. The [dependency graph](verify.py) checks 405 resources and 901 edges under dimension-order routing, reserved replies and always-accepting command sinks. Its acyclicity excludes circular waits in this abstraction. It does not guarantee service under indefinite stalls.
- [Bank safety](tb/cpu21_bank_formal.sv) checks a symbolic transition from arbitrary state for each fixed policy. The proof constrains commits to completed grants. It checks reset, stalled requests, reply errors, both acknowledgement phases and held data. A seven-step witness traverses a stalled write, delayed acknowledgement, refill and held grant. A live change to the policy strap can change the victim during a stall and is outside the [operating contract](../contract.md).

- [Arbiter safety](tb/cpu21_arb_formal.sv) replaces the controller with an unconstrained sink for one symbolic step. The actual arbiter must hold a parked selection, route acknowledgements, update outstanding bits and flag invalid keys. The modulo-16 distance to a continuously requesting home decreases on each competing admission. This bounds bypass to 15 grants when the sender holds a stalled request. It gives no wall-clock bound on the sink. A five-step witness admits a request, stalls another, and demonstrates admission and a different return together without fault.

## UVM on the timed bank

[The virtual sequence](tb/cpu21_smp_full_uvm.sv) runs 5,120 operations per policy through the same RTL bank and controller. Its passive monitor sends accepted operations and committed grants to the subscriber. The native cross covers five outcomes, two low tags, two ownership groups and two grant delays. The outcomes are a read after fill, early demand, competing walk, competing write and page change. Each of the 40 bins per policy received 32 samples. Both runs checked 256 writes, with zero errors and zero fatals. Each reported the two expected startup warnings about disabled DPI and component-name validation.

| Policy | Hits | Useful | Late | Canceled | Dirty evictions |
|---|---:|---:|---:|---:|---:|
| Baseline | 1,280 | 0 | 0 | 0 | 255 |
| Adaptive | 1,536 | 256 | 256 | 768 | 256 |

## Replay

Use the repository Verilator 5.054 and Accellera UVM 2020.3.2 installation, with Pyosys 0.71.post40 and the Slang frontend for SAT. Run these commands at the repository root.

```sh
make report CPU=21
make hardware-check CPU=21
make bank-proof CPU=21
make bank-mutation CPU=21
make full-uvm CPU=21
make g001 CPU=21 JOBS=2
make mesh-kernel CPU=21 GUEST_DIR=/path/to/packed/build
```

The report validates the historical archives first, checks [the current record](results.json), then compares the guest, source origins, VM, workloads, native coverage and network evidence with CPU20. The older snapshots preserve their original graduation status. Run `make -f graduation/tests.mk check` inside CPU21 for the detached audit. Use `python3 graduation/verify.py metrics` there for per-hart results.

`g001` reruns the non-Linux tests and compares the observations with the archive. `mesh-kernel` runs the two boot orders. Supply the directory produced by [the build script](kernel/build.sh) or pass `LINUX_TAR=/path/to/linux-6.12.60.tar.xz` instead. The 21 input files and symbols must match [the pin](kernel/pinned.json). `make qualification CPU=21 LINUX_TAR=/path/to/linux-6.12.60.tar.xz` rebuilds both guest profiles and all three waves. The committed archive excludes guest binaries and simulator build products.
