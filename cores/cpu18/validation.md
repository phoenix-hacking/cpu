# CPU18 results for Waves 1 and 2

The [requirement ledger](verification/requirements.json) records ten checked scenarios. V008, V009 and the cumulative G001 gate remain open. The [contract](contract.md) defines the system, memory size and assumptions behind each result.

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

## Reproduction and limits

Use Verilator 5.054 and Accellera UVM 2020.3.2. From the repository root, run `make wave1 CPU=18` or the cumulative `make wave2 CPU=18`. Fresh output appears in `cores/cpu18/obj_dir/wave1.json` or `cores/cpu18/obj_dir/results.json`. Compare the latter with [the committed results](verification/results.json). Run `make hardware-check CPU=18` for the synthesis-view loop audit and directory lint. The integrated system also passes the following lint invocation from the CPU18 directory with the pinned executable on PATH.

```sh
verilator --lint-only -DSYNTHESIS -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM --unroll-count 4 -f rtl.f --top-module cpu18_system
```

The cumulative 2,383 cells combine 2,300 directed indices, 64 UVM bins, two program runs, four stress runs, one lifetime sweep and twelve mutation outcomes. These are finite checks across different categories. They do not measure the fraction of hardware correctness or code coverage.

`make report CPU=18` replays the archive checks without a simulator. It recomputes cells, checks source hashes and interaction mappings, and runs [19 corruption tests](verification/test_archive.py). `make graduation CPU=18` must remain blocked by the [three outstanding requirements](wave-plan.md). No Linux boot, exhaustive liveness proof, timing or physical signoff is claimed for CPU18.
