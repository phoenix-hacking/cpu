# CPU5 executable checks and graduation mapping

[`sources.json`](sources.json) is the executable manifest: ordered compilation units, golden assets, exact campaign commands, nonvacuity thresholds and intended negative-test IDs. `make regress CPU=5` runs every declared campaign. `make report CPU=5` requires every corresponding source-bound build/run record and rejects missing, stale, empty or unexpectedly failed runs. The generated [validation record](../validation.md) contains measured counts and open ordinary covergroup bins.

## Campaigns

| Command / tier | Executed scope |
|---|---|
| `make fast-regress CPU=5` | 23 full-core programs under seeds 1/42, no stalls, and seed 20261205 with up to 31 delayed response cycles; independent instruction/memory checking |
| `make arch-test CPU=5` | Independent integer high products, RV64C encoding, CSR/WARL, PMP and Sv39/TLB/walker tests |
| `make fp-test CPU=5` | 17,856 external golden arithmetic vectors plus hand-derived boxing/classification/sign/rounding cases |
| `make l2-test CPU=5` | Refill, dirty eviction, errors/retry, flush, LR/SC, and an exact 1,350-cell AMO operand/lane/residency cross |
| `make soc-regress CPU=5` | Actual M/S/U firmware at three timing/seed configurations; ABI, RX/TX, timer, both PLIC contexts, exact MMIO side effects and signatures |
| `make uvm-regress CPU=5` | Nine positive UVM classes at two seeds, then two required checker rejections |

Positive classes are `cpu05_smoke_test`, `cpu05_integer_test`, `cpu05_atomic_test`, `cpu05_compressed_test`, `cpu05_fp_test`, `cpu05_csr_test`, `cpu05_memory_test`, `cpu05_fault_test` and `cpu05_reset_test`. Every program must reach its independently declared terminal PC and cause. The reset class must actually reset while an accepted memory transaction is outstanding and then finish the restarted program. FP runs cover all five rounding-mode program selections. Fault runs execute each of the six configured fault kinds.

The memory agent and scoreboard have separate byte stores. The passive monitor observes accepted core requests, matching responses, physical writeback requests and retirement. The scoreboard compares raw load/AMO values and SC outcomes at the bus boundary and interprets each instruction independently at retirement. A writeback cannot earn correctness merely by being stored and read back by the same driver.

### Atomic operand and residency cross

The L2 unit now enumerates **1,350 distinct checked cells**: nine AMO operations × three lane/width modes (lower AMO.W, upper AMO.W, AMO.D) × five old-value categories × five operand categories × hit/miss. Each value category has a width-specific representative: zero, one, signed maximum, signed minimum, and all ones. The old-value and new-operand categories vary independently, so signed and unsigned min/max cannot pass solely by receiving equal-sign operands.

The test establishes residency through ordinary accepted writes and conflicting reads. It samples the DUT's hit/miss counters around the AMO and requires the requested residency outcome before recording the cell. An independent byte-memory and arithmetic oracle checks the returned old word, full resulting word, and preservation of the unselected AMO.W half. Every response is held for three cycles and must preserve both valid and payload. The completion marker requires all 1,350 cells, not merely a nonzero aggregate; the canonical manifest rejects a shorter campaign. Fault/retry and LR/SC scenarios remain in the same unit after the cross.

This finite cross qualifies the stated operand categories on the implemented serialized L2 interface. Arbitrary operands, multi-outstanding cache implementations, and general RVWMO ordering remain separate obligations.

| Checker sensitivity test | Deliberately altered observation | Required rejection |
|---|---|---|
| `cpu05_word_mutation_test` | A word-operation destination's high sign bit | `CPU05_WORD_EXT` |
| `cpu05_fp_round_mutation_test` | One FP result's low bit | `CPU05_FP_ROUND` |
| Architecture unit `+MUTATE_TLB_PERMISSION` | A prior allowed executable translation replayed after its PTE lost X and SFENCE.VMA completed | `CPU05_TLB_PERMISSION` |

These runs contribute no successful coverage. The runner requires the exact fatal ID, zero unrelated UVM errors, one fatal summary and no positive completion record. Their purpose is to establish that a real corrupted observed value reaches the independent checker.

## Relation to the full stage specification

| Graduation requirements | Executed evidence | Remaining qualification |
|---|---|---|
| V001–V002: RV64 widths, M/C differences | Integer/C programs, architecture units, word-result checker negative | Broader instruction/operand/latency crosses and formal arithmetic proof |
| V003–V005: reservations, AMOs, ordering | Core atomic programs and independent L2 unit model | Constrained LR/SC progress under all allowed interference; a general weak-memory graph checker |
| V006–V008: F/D, rounding, FP state | External corpus, directed semantic tests, whole-core FP/CSR programs, disabled-FP fault | Unrestricted independent FP algorithm, all FP-state/context-switch crosses and arithmetic proof |
| V009: M/S/U and delegation | CSR unit and actual supervisor/user firmware; CPU6 extends independent multicore privilege checking | Every delegation/interrupt/status coincidence |
| V010–V014: Sv39 and walker ownership | Base/superpage/permissions/PMP/ASID/fenced-walk units and translated firmware | All page-boundary/fence-scope/global-entry/cache-pressure crosses |
| V015: code/translation synchronization | Local FENCE.I programs; CPU6 adds acknowledged remote code/remap scenario | Exhaustive translated-alias and permission-change combinations |
| V016: cache hierarchy errors | L2 dirty eviction/refill/flush error and retry tests | Larger hierarchy/resource scaling |
| V017: interrupt precision | Actual WFI/timer firmware, CSR interrupt tests | Every busy FP/divide/PTW/atomic coincidence and simultaneous fault combination |
| V018: platform/OS | Source-driven M/S/U ABI firmware, DTB, held RX/TX, PLIC priority/threshold/claim/completion and timer | Complete reproducible Linux userspace/SBI qualification as separately documented |
| V019: reset ownership | UVM resets overlapping accepted external memory work | All active-subsystem/reset-phase crosses; independently surviving warm-reset domains |

Named requirement IDs remain stable in the [full plan](../verification.md). This mapping records partial evidence within those requirements instead of turning a listed test class into a claim that every coverage cross or formal obligation passed.

The TLB permission negative runs the normal architecture unit and changes only its observed translation response at the directed permission-revocation boundary. It reuses the prior allowed physical translation while the independent expectation remains an instruction page fault. The runner requires exactly `CPU05_TLB_PERMISSION`, its matching stop record, simulator exit 1 and no normal completion marker. Other failures do not satisfy the experiment.

The [requirements ledger](requirements.json) retains every planned interaction and graduation obligation; measured ordinary UVM bins are a separate result.
