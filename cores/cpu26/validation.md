# CPU26 verification results

**All 12 CPU26 scenarios passed within the [CPU22-based contract](contract.md).** The [requirement ledger](verification/requirements.json) leaves G001 open for the later CPU23–25 integration. The [machine-readable results](verification/results.json) and [simulation markers](verification/transcript.txt) support a clean-checkout audit. The sum of 10,455 counts includes different kinds of checks, from individual bit masks to a whole paired execution. It is neither a percentage of hardware coverage nor a physical reliability estimate.

## System runs

| Configuration | Corrected | Cycles | Retired | Grants | Local | Remote | DRAM columns |
|---|---:|---:|---:|---:|---:|---:|---:|
| 128 harts, fixed placement | 0 | 3,011 | 1,408 | 384 | 96 | 288 | 736 |
| 128 harts, live relocation | 1 | 9,504 | 1,408 | 384 | 96 | 288 | 1,796 |
| 8 harts, Linux leader 0 | 0 | 268,737 | 26,628 | 3,940 | 1,852 | 2,088 | 2,568 |
| 8 harts, Linux leader 7 | 1 | 269,391 | 26,616 | 3,943 | 1,149 | 2,794 | 2,550 |

The [system bench](tb/cpu22_system_tb.sv) checked the platform boot hold, atomic tickets, stores, fenced reloads, retirement and interrupt reporting. Relocation split the 384 grants into 256 before and 128 after the move to controller 3. The monitor checked controller and generation. The recoverable runs invert bit 2 on the first consumed low codeword at home 0. The 128-hart tests each took four more cycles than the corresponding archived CPU22 run, about 0.13% fixed and 0.04% moving. The platform waits four cycles for the boot verdict. No extra modeled cycle was required to correct the line.

The two Linux 6.12.60 runs used the protected compute subsystem with the [pinned image](kernel/pinned.json) and the CPU22 boot harness. Both matched the archived CPU22 cycle and retirement counts for their respective leaders. The leader reached `start_kernel` and the other seven harts reached `smp_callin`. All harts completed the early vector and Sv39 placement probes, with 24 placement observations per boot. The tests stop in the kernel. They do not exercise a production EDAC driver, scheduler, user space or a 128-hart Linux boot. These cycle counts cannot predict the clock period after physical implementation.

Additional checks covered 8,886 NUMA requests with 22 moves at seed 26, an eight-hart ordering run with 45 AMOs and 29 retries, 21 SMT workload pairs per seed at 1 and 42, and 540 translation requests per seed at 22, 71 and 2026. Each translation run had 506 completions and 34 cancellations.

## Fault and checker evidence

The table gives the iteration order, outermost dimension first. Each packed map sets one bit after checking a distinct combination. Two-bit loops include the diagonal for single faults. Eight negative audit controls check whether missing or altered evidence is rejected. The [auditor](verification/report.py) requires every bit, the actual UVM cross counters, distinct pipeline site and cycle observations, the kernel entry PCs, and the named failure for each deliberately changed design. All tests use deterministic schedules unless a seed is listed.

| ID | Measured cases and outcome |
|---|---|
| V001 | [Memory](tb/cpu26_memory_tb.sv) tested read, full store and masked store against 72 singles and 2,556 distinct pairs per path. All 216 singles corrected, all 7,668 doubles contained. The independent oracle checks position, syndrome and resulting bytes. |
| V002 | [Parity](tb/cpu26_directory_tb.sv) tested both validity states over 528 masks on a 32-bit group. All 32 odd active changes detected. All 496 even active changes escaped parity as predicted. The 528 inactive cases suppressed data. |
| V003 | Four owners × four requesters × clean or modified × read, store or AMO × zero, one or two changed bits at home 2. The 96 controls returned the latest data, 96 corrected and 96 stopped. The monitor checked retained dirty authority and blocked success. This uses one representative instance of the common home RTL. Another 24 direct deposits crossed two authoritative sources, both lanes and six masks. All 16 correctable cases passed a second clean read. All eight uncorrectable cases stopped, including a mixed correctable and uncorrectable line. The modified cases also corrupted the stale home copy. |
| V004 | Two scrub phases × store, probe, eviction or correction × same or different word yielded 16 checks. An additional second upset invalidated a pending repair and produced poison. |
| V005 | [Pipeline](tb/cpu26_pipeline.svh) changed eight stored fields at dispatch, completion, retirement, redirect, loop branch redirect and ECALL trap wait. All 48 halted retirement before an incorrect commit. The four full-platform comparator groups also stopped at cycles 10, 24 and 50 and stayed stopped through three subsequent clocks. |
| V006 | Three comparator groups × four phases × four owners × four requesters yielded 192 checks. [Direct deposits](tb/cpu26_directory_faults.svh) independently changed tag, participants, ticket, modified state, sharer and snoop debt at rest, on routing, with a stalled probe and at acknowledgment. All 24 suppressed grants and memory commands. |
| V007 | [Service](tb/cpu26_tb.sv) exercised four domain/device assignments × three memory states × four retry budgets × five corruption lengths × two response delays. Of 480 reads, 240 terminated at the link and 80 returned poison. The 160 successful data returns included 96 retried reads. Additional cases checked a retried write, readback and wrong device. [UVM](tb/cpu26_uvm_top.sv) hit all 64 domain × retry count × response stall × severity cells. |
| V008 | A 258-event stream checked the first record, saturation, overflow, event during clear and the level interrupt. [Register tests](tb/cpu26_records_tb.sv) crossed four sources × four readers × two severities × two clear states × prior counts 254, 255 and 256. The host-side EDAC test replayed two actual samples and checked stop, isolation and acknowledgment decisions. Both RV64 firmware cases passed. |
| V009 | Six denial contexts × eight commands yielded 48 negatives. Authorized register and memory access, revocation, halt, resume, clean 64-cycle MBIST, persistent fault detection and boot refusal were checked separately. |
| V010 | Four writers × three other observers × four words under paired secret values gave 48 comparisons. Four domains × four words × held reply or active retry added 32 reassignment pairs. A separate SMT run compared all 105 public retirements including their exact cycles while changing sibling data. |
| V011 | Cold and warm reset each covered four MBIST phases, four poison request timings, pending scrub and lock. Four MBIST phases, pending scrub, held poison response and debug lock were repeated for each reset with an overflowing report, adding 14 checks. Across the service suite, 5,401 accepted requests resolved to 5,327 completions and 74 reset cancellations. |
| V012 | [Four recompiled mutants](verification/mutations.py) failed at the intended monitors. Disabling correction triggered `ECC_ORACLE`, ignoring invalidation triggered `STALE_SCRUB`, bypassing poison triggered `ECC_LEDGER`, and omitting authentication triggered `DEBUG_POLICY`. A compile failure does not count as a detection. |

The EDAC firmware executed on the local two-hart RISC-V processor. The second hart parked. Corrected and poisoned reads took 15,555 and 15,579 cycles respectively, including setup and drain. Each made exactly one notification and one acknowledgment. The callback carried the expected ticket, device, location, reason and requested action.

The UVM run finished with zero errors and zero fatals. Its 130 warnings comprise two notices about disabled DPI features and 128 reads of volatile register mirrors. The passive monitor and predictor explicitly compare the sampled interface values with the predicted record on response and before clear.

The even-weight parity aliases are deliberately observed silent changes for the parity-only example. In the exhaustive SECDED matrix, no fault was inactive, silently corrupting or detected without containment. Link exhaustion prevents the underlying memory check, so those cases contribute no claim about memory correction. The full protection claim excludes higher-weight aliases and faults outside the selected structures.

## Engineering trade-offs

| Service scan period | Scans in 512 clocks | Clocks until repair |
|---:|---:|---:|
| Disabled | 0 | No repair |
| 1 | 511 | 17 |
| 4 | 128 | 62 |
| 16 | 32 | 242 |

This sweep used a single latent error and an otherwise idle port. Under load, demand accesses take priority. Link retransmission can recover an intact request before APPLY. Retrying a poisoned owner cannot recover committed bytes.

| 64-bit encoder and checker | Check bits | Generic gates | Logic levels |
|---|---:|---:|---:|
| Parity | 1 | 127 | 7 |
| Systematic SECDED, implemented | 8 | 1,375 | 81 |
| Balanced SECDED experiment | 8 | 799 | 20 |

[Generic synthesis](verification/cost.py) uses Yosys without ABC or a cell library. The parity variant detects only. Both ECC variants also locate and correct. Four homes × 16 slots × five copies × 128 data bits give 40,960 protected payload bits and 5,120 ECC bits. The service SRAM adds 128 ECC bits for 1,024 payload bits. These figures exclude control parity, replicas, logs and glue.

The [symbolic proof](verification/formal/prove.py) reduced six combinational obligations to true for every input valuation. They cover clean decoding, single correction, double detection and output suppression, arbitrary-mask parity, linearity and equivalent balanced check generation. The balanced implementation is an experiment. All processor tests use the original encoder. Synthesis-mode lint of the fabric and service controller and hierarchical elaboration of the 64-tile platform passed. Sequential whole-system proof, physical timing, CDC/RDC, FIT, cryptographic validation and general noninterference remain outside this evidence.
