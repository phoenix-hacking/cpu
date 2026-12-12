# CPU2 executable standalone regression

This document maps [`cores/cpu02/tb/cpu02_tb.sv`](../tb/cpu02_tb.sv) to the CPU2 curriculum's
stable requirement IDs. The executable suite preserves CPU1's RV32I teaching EEI
and adds actual pipeline checks. It does **not** claim that the entire future
UVM/formal graduation plan is closed; see the [full plan](../verification.md)
and the separate UVM results for their scope.

## Independent checking

The architectural oracle is the **unchanged**
[`cpu01_ref_pkg::cpu01_reference`](../tb/cpu01_ref_pkg.sv). It executes original
instructions in program order without calling the DUT decoder, ALU, forwarding,
or stage-control logic. Every complete retirement record is compared, including
PC, next PC, original instruction, order, destination write, memory address/masks,
raw memory data, and trap metadata. Successful instruction counts exclude traps.

The endpoint and reference have separate byte arrays. A temporary third reference
instance builds an ordered list of permitted data transactions before execution.
The bus monitor checks a data request against that list **at acceptance**, before
a store may modify endpoint memory. This catches a wrong-path store or a younger
store behind an older fault even when register outputs look correct. Data read
responses are also checked against independently computed values, and every byte
of final memory must agree. The planner uses the same independent ISA semantics
as the live checker; it is a second checking boundary, not a second independent
ISA implementation.

Instruction fetch is speculative. The bench deliberately permits extra fetches
and never equates fetch count with retirement count. The I endpoint supports an
old response and a new request at the same rising edge, processing the response
first. I and D acceptance/response delays are independent. Requests remain stable
while blocked, including a presented wrong-path fetch that must be accepted and
drained after redirect. The terminal trace may appear before `halted_o` while that
fetch drains; `halted_o` requires no outstanding ownership and freezes the cycle
counter.

Reset follows the executable contract: reset the core **and both endpoints**.
Old transactions are cancelled together. An unsolicited stale response after
reset is not injected as a legal test of this interface. Late responses after a
branch redirect are legal and explicitly tested.

## Executed-scenario mapping

The following are implemented test families. A scenario ID marks exercised
portions of the broader curriculum requirement; it does not stand for an
exhaustive proof of every theoretical cross-product in the original plan.

| Requirement | Executable stimulus and checking |
|---|---|
| CPU02-V001 | `dependency_distance_*_source_*`: all distances 1–4 and both source positions, distinct values, same-register operands, and x0 writes. Explicit 4×2 counters must be nonzero. `wb_operand_survives_unrelated_mem_wait` additionally requires WB forwarding into stalled EX and verifies the value survives after WB drains. |
| CPU02-V002 | `youngest_of_two_writers_both_sources`: repeated different values to one register, followed by a two-source consumer. Debug coverage requires simultaneous matching MEM/WB producers on each source; architectural checking verifies youngest value selection. |
| CPU02-V003 | `load_use_consumer_*`: delayed-load consumers in arithmetic rs1/rs2, branch comparison, another load's address, and store data. A real load-interlock event is required. |
| CPU02-V004 | `store_address_and_data_forwarding`: independently produced address/data, byte update followed by a word reload, and hand-calculated lane result; bus permission checking prevents duplicate/incorrect writes. |
| CPU02-V005 | `taken_branch_kills_younger_*`: younger register write, store, illegal encoding, and instruction-fetch error. Killed words cannot retire/trap or issue a data side effect. |
| CPU02-V006 | `older_load_fault_younger_*`: long-latency older access fault with younger branch, store, or illegal instruction. Older register state survives; no younger store request is permitted. |
| CPU02-V007 | `dual_backpressure_then_branch_redirect`: independently held I/D requests and delayed load, then dependent redirect. Both request-stall counters must increment and the final value is checked by hand and model. |
| CPU02-V008 | `redirect_with_immutable_held_fetch` and `accepted_late_wrong_path_fetch`: held and already-accepted wrong-path fetches return late, including an injected fetch error. Nonzero held-request redirect/discard events are mandatory. |
| CPU02-V009 | `mixed_memory_fence_resource_pressure`: repeated store/FENCE/load/arithmetic/store/jump sequences with delayed data completion. Actual simultaneous I/D ownership is required. |
| CPU02-V010 | `jalr_new_target_source_*` and `branch_new_alu_value_signed_and_unsigned`: ALU/load-produced JALR targets, rd=rs1, low-bit clearing, signed versus unsigned branch tests, and untaken misaligned hypothetical targets. Inherited cases add all branch predicates and taken misalignment traps. |
| CPU02-V011 | `metamorphic_fast_image` versus `metamorphic_delayed_identical_image`: one stored byte image, two timing schedules, exact equality of every DUT retirement event and event count. Each run also passes the independent model and memory checks. |
| CPU02-V012 | Ten reset/restart cases: held I request, pending I response, occupied ID/EX/MEM/WB, held D request, pending D response, occupied returned-word IF buffer, and active redirect. Reset is asserted at the observed phase before another active edge; each fresh image must restart with zero prior architectural/counter state. |

The inherited CPU1 corpus covers all **40 base operations**, arithmetic corner
operand pairs, all 32 shift amounts, immediate extremes, every byte lane,
sign/zero extension, x0 destinations, backward loops, JAL/JALR, FENCE reserved
fields, ECALL/EBREAK, illegal function fields and unsupported extensions,
misaligned accesses, and fetch/load/store errors. A seeded 2,000-instruction
mixed stream supplements directed tests. Error injection is selected from the
reference's current address, not indiscriminately applied to every memory
instruction.

## Nonvacuity and internal observations

Debug signals are observation only, never the architectural oracle. The bench
samples combinational stage/events before the rising edge and retirement after
state updates. It checks held IF/ID/EX/MEM instruction identity (PC, encoding,
sequence) across stalls while accounting for kills. EX operand snapshots may
legitimately refresh from bypass; they are not incorrectly required to freeze.

The final gate requires all five stage positions observed, at least three stages
occupied simultaneously, MEM and WB forwarding, load interlocks, memory stalls,
redirects, discarded fetches, redirect during a held I request, actual split-port
overlap, same-edge old-I-response/new-I-request turnover, WB operand capture
during an unrelated MEM wait, I/D request stalls, every dependency-distance/source bin, every reset
phase, and at least one passing test for each CPU02-V001–V012 ID. These are targeted
functional counters, not exhaustive toggle/code/cross coverage or formal proof.

`+NO_STALLS` disables background random stalls. Directed holds/delays remain
active, so a no-background-stalls run still exercises recovery and interlocks.
`+MAX_DELAY=N` controls the bounded random delay; explicit directed delays are
reported by their scenarios. Xorshift program and bus generators have separate
reproducible state derived from `+SEED=N`.

### Measured dependency product and reset register checks

The standalone campaign also enumerates **480 finite dependency cells**:
four producer/consumer distances, both consumer source positions, all ten
register ALU operations, three destination aliases (distinct, producer, other
source), and two older-memory schedules. Each cell identifies the consumer by
its actual PC, requires exactly one observed execute transfer and exactly one
independently checked retirement, and records the selected forwarding source.
The delayed-memory schedule must observe a real MEM stall. The original eight
hand-calculated SUB distance/source controls remain in the suite.
The load is older than the selected producer and consumer; it can finish before
the selected consumer reaches EX. This dimension therefore records a prior
memory-delay schedule, not a measured consumer-by-stalled-EX cross. The separate
`wb_operand_survives_unrelated_mem_wait` case requires actual WB capture in a
stalled EX stage. The full source-stage and stall-vector products remain open.

Every one of the ten reset scenarios now exposes all 31 architectural register
reset values before overwriting them, then dirties every register with a
distinct value. Reset cannot be targeted until both complete masks have been
observed by the retirement checker. The restarted epoch repeats the zero-read
and dirty-write sequences before its original two-instruction result test.
This prevents stale registers from escaping detection simply because restart
software overwrites them before reading them. The raw log records actual
occupied-stage, redirect and pending-owner values at reset, then the complete
64-instruction restart result.

`report-interactions.py` validates all 480 dependency cells and all 20 reset
antecedent/restart epochs in each of the four canonical timing/seed runs. It
binds the raw logs, run provenance, build and current sources and saves
[`interactions.json`](evidence/interactions.json). Its `--bind` option records
these as **partial interaction evidence** for V001 and V012; other producer
stages, stall vectors and reset coincidences are not inferred from these
witnesses. `test-interactions.py` rejects missing, duplicated and malformed
cells, zero execute/retire counts, incomplete GPR masks and absent reset
antecedents.

The isolated `check-reset-mutation.py` experiment removes only x31's reset
assignment from a copy of the actual CPU2 RTL. It requires a current passing
baseline and then an exact architectural mismatch in
`restart_after_reset_phase_0`. Failed compilation, a timeout, a different
failure, or success cannot qualify as detection. Production RTL remains
unchanged; the executable mutant, logs and source hashes are retained in its
[`reset-mutation.json`](evidence/reset-mutation.json) record.

```sh
make fast-regress CPU=2 JOBS=1
python3 cores/cpu02/verification/test-interactions.py
python3 cores/cpu02/verification/report-interactions.py --bind
python3 cores/cpu02/verification/check-reset-mutation.py
```

## Running and checker-negative validation

The repository's CPU2 make targets select this bench. For a direct build:

```sh
mkdir -p build/cpu02/fast
.tools/python/verilator/bin/verilator --binary --timing --assert --trace -Wall \
  -j 2 --top-module cpu02_tb --Mdir build/cpu02/fast -o cpu02_tb \
  cores/cpu02/rtl/cpu01_pkg.sv cores/cpu02/rtl/cpu02_pkg.sv cores/cpu02/rtl/rv32i_decode.sv cores/cpu02/rtl/rv32i_alu.sv \
  cores/cpu02/rtl/cpu02_core.sv cores/cpu02/tb/cpu01_ref_pkg.sv cores/cpu02/tb/cpu02_tb.sv
build/cpu02/fast/cpu02_tb +SEED=1
build/cpu02/fast/cpu02_tb +SEED=42
build/cpu02/fast/cpu02_tb +SEED=1 +NO_STALLS
build/cpu02/fast/cpu02_tb +SEED=20261205 +MAX_DELAY=31
```

`+VCD` writes `build/cpu02/cpu02.vcd`. A checker-negative run with `+MUTATE_TRACE`
flips the first observed destination bit before comparison. It must print
`MUTATION_TRIGGERED` and terminate with `Architectural retirement mismatch`;
a successful exit is a verification failure. This validates the retirement
checker, not mutation coverage of every internal pipeline bug.

## Evidence and limits

The initial implementation was built with **Verilator 5.054**, `-Wall`, timing,
assertions, and tracing enabled. All four standalone configurations passed:

| Configuration | Tests | Compared architectural events | Base operations | Illegal encodings | Metamorphic events |
|---|---:|---:|---:|---:|---:|
| `+SEED=1` | 72 | 6,952 | 40/40 | 13 | 853 |
| `+SEED=42` | 72 | 6,962 | 40/40 | 13 | 857 |
| `+SEED=1 +NO_STALLS` | 72 | 6,952 | 40/40 | 13 | 853 |
| `+SEED=20261205 +MAX_DELAY=31` | 72 | 6,962 | 40/40 | 13 | 852 |

Each run exercised all 12 requirement IDs and all ten reset phases. The campaign
compared **27,828 architectural events**. The trace-bit checker-negative test
failed at the intended architectural comparison. Initial review logs are under
`build/cpu02/results/standalone-review-*.log`; generated build logs are disposable,
so retain their summaries and source hashes with repository evidence for a release.

The reusable [`check-cpu02-mutations.py`](../../../tools/check-cpu02-mutations.py)
builds an unmodified baseline and two isolated RTL copies: older-WB forwarding
priority over younger MEM, and an IF/ID kill incorrectly gated by readiness.
It requires a successful build followed by a specific architectural or data-side-effect
checker failure. A compiler failure, timeout, coverage failure, or clean test exit
does not count as detecting the mutation. Production-source hashes are checked
before and after. Run it with:

```sh
python3 tools/check-cpu02-mutations.py
```

The default report is `build/cpu02/results/rtl-mutations.json`; the initial
review snapshot is [cpu02-mutations.json](evidence/rtl-mutations.json).
That snapshot records a passing unmodified baseline and **2/2 detected RTL
mutations**. Both mutant builds succeeded under `-Wall`; both executions failed
at `Architectural retirement mismatch`. The report includes the original source
hashes, each compiled core hash, exact commands, exit codes, log paths, and
confirmation that production sources were unchanged.

The parseable summary is `PASS CPU02 tests=... compared_events=...
base_operations=40/40 illegal_encodings=... seed=... stalls=... max_delay=...`.
Additional `COVER CPU02-Vxxx` and `COVER CPU02 mechanisms` lines preserve the
nonvacuity counts. Logs must retain tool version, source revision, and command.

The suite does not implement privileged CSRs/interrupt delivery, caches, an
architectural certification claim, independent-core reset with traffic retained,
or a formal proof. Those are explicit later-stage or separate verification
obligations. A passing seeded campaign is evidence for the executed parameter
and stimulus set, not proof that all possible instruction/timing combinations
are correct.
