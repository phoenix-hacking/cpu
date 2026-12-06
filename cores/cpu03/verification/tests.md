# CPU3 verification: cached RV32IMC

CPU3 keeps CPU2's in-order pipeline and adds instructions with different lengths,
an iterative M execution unit, and separate blocking instruction and data
caches. Its tests therefore check both architectural results and ownership of
transactions that can outlive a pipeline instruction or reset request.

## Executable layers

| Layer | Executable | What it establishes |
| --- | --- | --- |
| Independent architectural regression | `cores/cpu03/tb/cpu03_tb.sv` | Full retirement record comparison against `cpu03_reference`, including original compressed bits, byte PC, next PC, destination data, trap metadata, memory masks and raw aligned data. |
| Independent compressed decoding and arithmetic units | `cores/cpu03/tb/cpu03_unit_tb.sv` | All 49,152 halfwords with a compressed quadrant, eight M operations, cancellation, and reset while arithmetic is active. |
| Cache ownership and fault units | `cores/cpu03/tb/cpu03_unit_tb.sv` | Dirty victim retention, delayed writeback/refill, failed beats, partial-fill invalidation, and reset at cache beats. |
| UVM integration | `cores/cpu03/verification/uvm/cpu03_uvm_pkg.sv` | Reusable agents, monitored retirement, independent scoreboard, coverage, and seeded stimulus; consult the generated evidence for the tests actually run. |

The standalone whole-core suite runs 78 tests. It preserves the 40 RV32I
operation categories and adapts the 13 illegal-encoding checks to the new ISA:
M and FENCE.I are now legal, and a halfword-aligned branch target is legal under
IALIGN=16. An unsupported register funct7 and an unsupported FENCE funct3
replace the former unsupported-M and unsupported-FENCE.I examples.

The source of truth for a pass is the executed log and source-bound verification
evidence. The test count is not a claim that the entire architectural state
space has been exhausted.

## Independent architectural model

`cores/cpu03/tb/cpu03_ref_pkg.sv` contains the instruction-at-a-time oracle. Its base integer
semantics are adapted from CPU1's independently authored model. Its compressed
immediate mapping is written as arithmetic from the ISA tables. It never calls
the DUT decompressor, decoder, ALU, multiplier, or divider. Its multiplication
uses full-width SystemVerilog arithmetic and its division uses explicit checks
for zero divisors and signed overflow before host `/` and `%` operations.

The public class API is:

```systemverilog
cpu03_reference model;
model = new();
model.put_half(address, compressed_instruction);
model.put_word(address, instruction_or_data);
expected = model.step(fetch_error, data_error, fetch_fault_address);
```

The model exposes byte-addressed memory, `regs`, `pc`, successful-instruction
`order`, and operation counters. The returned type is the common
`cpu01_retire_t`. A compressed retirement contains the zero-extended original
16-bit encoding and a two-byte sequential/link increment. A 32-bit instruction
starting at byte offset 14 can cross a 16-byte cache line. If its second half
faults, its retirement PC remains the original instruction PC, `insn` is zero
under this teaching trace contract, and `tval` identifies the second-half
address. Fetch errors come from the independently configured memory fault plan.

The 26 compressed execution categories are ADDI4SPN, LW, SW, ADDI/NOP, JAL, LI,
ADDI16SP, LUI, SRLI, SRAI, ANDI, SUB, XOR, OR, AND, J, BEQZ, BNEZ, SLLI, LWSP,
JR, MV, EBREAK, JALR, ADD, and SWSP. Standard integer hints execute their defined
no-effect behavior. Reserved zero immediates, reserved zero register fields,
RV64-only arithmetic, RV32 reserved shift encodings, and unsupported
floating-point compressed forms are checked as illegal.

## Cache checks do not make architectural stores update backing memory

The testbench maintains two separate memories. The architectural model updates
its own bytes when a store retires. The external memory agent updates backing
bytes only when an accepted bus write completes successfully. This distinction
is necessary for a writeback cache: an architectural value may exist only in a
dirty cache line for many cycles.

Every writeback word is checked against the independent architectural bytes.
The first beat must belong to a line with a retired dirty-byte owner. The test
also verifies stable held requests, aligned word ownership, single outstanding
responses per endpoint, and cancellation of old endpoint credits by joint
reset. A failed write does not modify backing bytes. Normal memory tests end
with FENCE.I and compare all 65,536 backing bytes with the architectural model.

Uncached accesses are checked against a separate queue obtained by running an
independent model over the program image before execution. A missing,
duplicated, misaddressed, or wrongly masked device request fails immediately.
Instruction fetches into the device aperture are forbidden. The whole-core
fixture uses deterministic byte storage in the device aperture; actual UART,
timer, GPIO, and DMA semantics belong to CPU4's platform verification.

## Stable scenario IDs and concrete checks

| ID | Whole-core stimulus and checks | Additional unit depth |
| --- | --- | --- |
| CPU03-V001 | All four multiply results across an eight-value operand cross product, with ordinary destinations and x0; high halves distinguish signed/signed, signed/unsigned, and unsigned/unsigned products. | Iterative unit arithmetic matrix. |
| CPU03-V002 | DIV, DIVU, REM, REMU over the same corner pairs and 192 independently seeded operand pairs; zero, minimum signed value, −1, and remainder signs are included. | Additional unit operand cross products. |
| CPU03-V003 | Reset during a live divide, followed by a changed program and fresh data image; no old result may write new state. | Explicit arithmetic abort and reset phases. |
| CPU03-V004 | All 26 compressed families execute through fetch/decode/retire; hints and reserved forms have directed programs. | Exhaustive compressed halfword legality and expansion comparison against the independent oracle. |
| CPU03-V005 | Mixed 16/32-bit placement and a 32-bit instruction beginning at offset 14; a second-line fetch error must report original PC 14 and fault address 16. | All compressed encodings complement, but do not replace, fetch-assembly tests. |
| CPU03-V006 | Addresses 0x8000 and 0x8400 collide in the default direct-mapped cache; clean and dirty replacements must select the correct tag. | Focused tag and replacement sequences. |
| CPU03-V007 | Delayed same-index dirty writeback and refill; independently checked victim addresses/data and subsequent loads. | Held victim payloads and demand ownership. |
| CPU03-V008 | All byte lanes, signed and unsigned byte/halfword loads, masked stores, dirty eviction, and reload. | Cache mask cases. |
| CPU03-V009 | Fault each of four refill beats and each of four dirty writeback beats; a maintenance writeback error reports its victim word. | Partial fill must never become a valid line; failed writeback ownership is retained according to the cache contract. |
| CPU03-V010 | Execute a cached function, replace its instruction through D-cache, execute FENCE.I, and call it again; the result changes from 1 to 99. | Maintenance state and outstanding response checks. |
| CPU03-V011 | Three masked uncached writes and four reads, including a load to x0, match an independently planned queue exactly once; no data-cache hit or miss is allocated. | Bypass protocol checks. |
| CPU03-V012 | Reset during live I-cache and D-cache refills, then execute a different image and data value. | Reset at individual writeback/refill beats. |

The suite rejects zero-hit required scenario IDs, missing base/M/compressed
operation families, absent split fetches, absent M busy cycles, and absent
writeback checking. Unit and whole-core counts are reported separately; an
exhaustive decoder input count does not imply exhaustive pipeline behavior.

## Reproduction and negative checking

Use the repository Make targets for the complete source order and pinned tool
versions. Standalone binaries accept `+SEED=N`, `+MAX_DELAY=N`, `+NO_STALLS`, and
`+VCD`. Reset, cache, and arithmetic tests run under the same seeded independent
instruction/data endpoint delays as the architectural programs.

`+MUTATE_TRACE` flips one observed destination bit before comparison. It must
fail with `CPU03_DIFF` after printing `MUTATION_TRIGGERED`; a timeout, build
failure, or unrelated assertion is not an accepted checker-negative result.
This checker test is distinct from an RTL mutation. The evidence distinguishes
which negative checks and RTL mutations were actually executed.

## Normative references and limits

The implementation and oracle pin the RISC-V ISA release **20250508**:

- [M extension v2.0](https://docs.riscv.org/reference/isa/v20250508/unpriv/m-st-ext.html): high-half signedness, division rounding, zero divisors, and signed overflow.
- [C extension v2.0](https://docs.riscv.org/reference/isa/v20250508/unpriv/c-st-ext.html): integer compressed expansions, hints/reserved encodings, IALIGN, and link increments.
- [Zifencei v2.0](https://docs.riscv.org/reference/isa/v20250508/unpriv/zifencei.html): same-hart instruction/data synchronization and ignored reserved instruction fields.

This suite has no Spike/Sail differential claim, architectural certification,
formal proof, FPGA timing result, or multiprocessor coherence claim. CPU3 uses
terminal teaching traps; machine/user protection and resumable traps begin in
CPU4. Cache geometry and measured cycle counts describe this implementation,
not a commercial-core performance prediction.

## Directed UVM family closure

`cpu03_compressed_test` retains its eight mixed compressed stress streams and adds one executable program for each of the 26 compressed families. Each uses an independently interpreted encoding, valid stack/data/link setup, and the normal retirement/cache checks. C.EBREAK terminates according to the CPU3 contract. Arithmetic streams now include PC-relative AUIPC and a taken branch that must skip an illegal word. These additions exercise actual instructions; they do not sample a covergroup directly from the selected scenario name.

The [requirements ledger](requirements.json) retains the broader per-family, operand, timing, reset and fault crosses even when all defined UVM bins are hit.

## Executed checker-negative graduation gate

The exact required checker experiments are recorded in [checker-negatives.json](evidence/checker-negatives.json). Each is paired with a passing unmutated run of the same source-bound binary. The extractor rejects multiple actual fatal records even if the UVM summary says one, unrelated failures, positive completion markers, and retained negative-run coverage. Regenerate the record with `python3 tools/report-checker-negatives.py --cpu 3` from the repository root after the canonical regression. This closes only the specific checker-sensitivity obligation; the [requirements ledger](requirements.json) separately retains every mandatory scenario, interaction cross and formal/graduation obligation.
