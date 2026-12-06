# CPU7 executable scenario mapping

The [implementation contract](contract.md) defines the executable milestone. The [graduation plan](../verification.md) is broader: a named scenario exercised below does not imply every requested cross, formal obligation or inherited OS milestone has closed.

## Unit suite

`tb/cpu07_unit_tb.sv` compares pairing against independently enumerated operand/function expectations and predictor state against an integer-table/queue reference. It does not reuse the RTL's pairing decoder or RAS update function.

The directed unit campaign contains 119,308 pairing checks and 48 RISC-V call/return hint checks. It compares all exposed predictor debug fields on every predictor clock and checks lookup results against independently maintained tables and RAS contents. Its predictor stimulus accepts 498 lookups, resolves 495, cancels two and cold-resets one unresolved context. Four stale resolution attempts must have no state effect. The campaign includes one further initial reset.

| Requirement | Executable unit evidence | Remaining scope |
|---|---|---|
| CPU07-V001 | Thirty simple ALU encoding templates crossed with all older destinations and four alias placements; all eight rejection reasons | Mixed-unit pairing is intentionally serialized |
| CPU07-V002 | Older destination versus each used younger source; x0 exclusions | Same-cycle dependent forwarding is not implemented |
| CPU07-V003 | WAW rejection and permitted WAR; RV64 OP/OP-32 function-field enumeration | Younger-wins WAW policy is not implemented |
| CPU07-V005 | Explicit fault inputs reject either lane with oldest-fault priority | Arbitrary partially complete mixed-unit bundles |
| CPU07-V006 | Invalid lane masks and unavailable resource input | Every future pipeline stall combination |
| CPU07-V007 | Taken/not-taken saturation, alternating outcomes and BTB-index collisions | Complete direction/target coverage crosses |
| CPU07-V008 | Four-bit gshare with delayed resolution, saved-index comparison, cancellation and stale-token rejection | Multiple unresolved or nested speculative branches |
| CPU07-V009 | Full-PC BTB tags, halfword PCs, false control entry removal and changed targets | Two control-flow instructions in an accepted group |
| CPU07-V010 | Eight-entry RAS overflow/underflow, full-content rollback, x1/x5 hints and coroutine pop/push | Deep speculative call chains beyond one live context |
| CPU07-V011 | Memory/FP/M/CSR classes excluded from the two simple ALU lanes | Multiple functional-unit completion arbitration |
| CPU07-V012 | Cancel/invalidate/reset with a live prediction; late/duplicate token attempts | Independent reset domains and deeper queues |

## Architectural and coherent-system suite

`tb/cpu07_tb.sv` executes 36 cases per timing/seed configuration. Four baseline cases compare one versus two lanes with prediction disabled. Each of sixteen workload families then runs with bimodal prediction and one active hart, and with gshare and two active harts. The inactive hart executes WFI; it is still connected to the coherent system.

The independent `integer_stream_model` decodes its own instruction bytes, tracks GPRs and byte memory, and checks each ordered retirement. A separate memory endpoint models backing RAM. A coherence ledger compares physical values at serialization; a pending-store ledger pairs externally visible stores with later retirement. Per-clock checks enforce held request payloads, retirement prefixes and private-cache permission compatibility.

| Workload family | New mechanism exercised | Requirement IDs |
|---|---|---|
| Independent arithmetic | Real simultaneous two-lane retirement; one/two-lane register equivalence | V001, V003 |
| Serial dependency chain | RAW pairing rejection and limited width benefit | V002 |
| Repeated destinations | WAW rejection | V003 |
| Older-read/younger-write | WAR correctness with pre-group operand reads | V003 |
| Mixed C/32-bit stream | Candidate length, fetch-word straddles, ADDIW sign extension | V001, V009, V012 |
| M operations between ALUs | Serial M resource, RV64/W results and zero divisors | V002, V011 |
| Byte/halfword/word/doubleword memory | One data port, sign extension, lane masks and retired-store ownership | V002, V011 |
| Branch loops and skipped stores | Redirect recovery; no forbidden store effects | V004, V005, V007 |
| Nested x1/x5 calls | JAL/JALR/C.JR, RAS hints and return targets | V004, V010 |
| Aliased conditional branches | Tagged BTB and direction collisions | V007, V008, V009 |
| Younger illegal instruction | Older result survives; younger fault retires precisely; pre-trained BTB context is invalidated | V005, V012 |
| Older illegal instruction | No younger register or store effect; pre-trained BTB context is invalidated | V005, V012 |
| Misaligned store | Precise fault, absence of physical store and pre-trained BTB invalidation | V005, V011, V012 |
| Self-modifying code | Coherent instruction bytes and local FENCE.I | V009, V012; inherited CPU06-V009 subset |
| Constrained integer streams | RV64/W arithmetic and variable dependency patterns | V001–V003 |
| Wrong-path physical fault | A predicted fetch past RAM fails; actual taken jump succeeds | V004, V012 |

Every configured campaign must execute all 36 cases, at least 200 paired retirements, 500 predictions, 10 recoveries, 100 compressed instructions, 144 retired 32-bit instructions crossing a 64-bit fetch-word boundary, 21 loads, 100 multiply/divide instructions and exactly nine directed architectural traps. The mixed-length block deliberately begins at offset four; its 32-bit instructions begin at offset six, so this measures real instruction assembly across words. These are minimum exercised-case checks, not coverage percentages.

The width comparison is controlled most directly by the no-stalls configuration. Delayed configurations consume different memory-delay draws when width changes request counts; their cycle numbers are observations rather than paired identical-latency experiments. The dependency test includes setup/teardown, so a small cycle difference does not mean the dependent body paired.

## Inherited checks and remaining gates

Keep the CPU5 architectural, privilege, translation and FP suites and CPU6 coherence/atomic suites in the regression dependency chain. The CPU7 standalone interpreter intentionally covers its generated integer/control programs, not all legal RV64 instructions. UVM execution, coverage measurements and checker-negative evidence are recorded separately in the maintained validation report after their campaigns run.

Full CPU07-V004/V005/V006/V008/V011/V012 graduation still needs overlapping pipeline groups, partial completions and deeper recovery interactions. Supervisor/SMP Linux, all inherited extension coverage, formal proofs, clock-domain implementation and physical timing remain independent gates. A passing stage-specific executable milestone does not remove these requirements.

## UVM scenario mapping

The environment in `verification/uvm/` drives the same two-hart hardware through constrained-random program transactions. Each transaction supplies the workload family, width and prediction configuration, active-hart count, physical-memory delay limit and stimulus seed. A class-based driver coordinates reset and execution. The fixture supplies clock, instruction-image construction and the backing-memory endpoint; passive UVM analysis subscribers own architectural, predictor and coherence checking while external control is enabled.

| UVM test | Transactions per seed | Purpose |
|---|---:|---|
| `cpu07_smoke_test` | 2 | One-lane/prediction-disabled baseline followed by a dual-lane compressed stream |
| `cpu07_pairing_test` | 6 | Independent pairs, RAW, WAW, WAR, mixed C/32-bit and serial multiply/divide |
| `cpu07_prediction_test` | 8 | Loops, nested returns, aliased branches and wrong-path physical faults in both bimodal and gshare modes |
| `cpu07_memory_test` | 3 | Load/store widths, self-modifying code with FENCE.I, and constrained integer streams on two harts |
| `cpu07_fault_test` | 3 | Younger illegal, older illegal and misaligned-store exceptions with precise effects |
| `cpu07_reset_test` | 4 | Two runs interrupted after at least eight retirements with an accepted memory request outstanding, each followed by a completed cold-reset run |

The declared positive campaign runs each test with seeds 1 and 42. It contains 52 program transactions: 48 normal completions and four deliberately aborted reset epochs. These are declared campaign requirements; the [validation record](../validation.md) identifies which source snapshot actually executed them.

The passive monitor samples candidate and predictor controls before the active edge, then checks their resulting state after the edge. This preserves the ownership relationship between a saved lookup and the state it changes. The scoreboard independently checks pairing legality, lookup history and index, direction-counter training, token identity, committed/speculative history, RAS depth and return targets. Each hart's architectural stream passes through the independently decoded integer reference in lane order. A separate physical-address ledger checks coherent values at serialization and matches each visible store to its retirement.

Functional covergroups record workload, width, prediction mode, active-hart count, retirement lane, instruction length and class, fetch-word straddling, trap status, saved predictor index/history, BTB hit, predicted direction, RAS depth, pairing reason and interrupted reset. The mixed-length scenario also requires exactly 48 retired word-straddling instructions per active hart. Defined bins remain explicit even when the current integrated policy cannot hit them; the generated report lists unhit goals. For example, the standalone pairing unit accepts explicit fault/resource inputs that the current integrated core handles by serializing or filtering candidates. Its direct unit evidence does not artificially count as an integrated UVM covergroup hit.

### Checker-negative experiments

| Test | Injected monitor corruption | Required fatal ID |
|---|---|---|
| `cpu07_mutation_test` | Increment the first younger retirement's order number | `CPU07_DIFF` |
| `cpu07_saved_history_mutation_test` | Change the first accepted lookup's saved direction index | `CPU07_PREDICTOR_CONTEXT` |

Both use UVM factory overrides of the passive monitor. The hardware and reference expectation remain unchanged. The runner accepts a negative experiment only when the exact declared fatal occurs; an unrelated failure, an unexpected pass or reaching `CPU07_MUTATION_MISSED` fails the campaign. Negative runs do not contribute positive coverage.

The positive marker is `UVM_INFO ... [CPU07_CHECKED]` followed by `programs`, `completed`, `reset_epochs`, `events`, `pairs`, `straddles`, `predictions`, `predictor_checks` and `coherence_checks`. The manifest binds the executable, source inputs, exact command, log and coverage file before a report can be generated. See the [shared verification workflow](../../../verification/README.md) for tool pinning and the evidence contract.

### Reading the recorded coverage gaps

The maintained campaign records 86 of 98 ordinary UVM bins hit, with no ignored or illegal bins defined. The twelve open goals are explicit older-fault, younger-fault and resource-unavailable pairing reasons; lookup histories 8, 9 and 12; and RAS depths 3 through 8. The integrated core filters or serializes the first three conditions, while the current directed instruction programs do not produce the latter nine lookup states.

The unit suite separately drives the pairing fault/resource inputs and deep RAS transitions. Those results remain unit evidence; they do not increment the integrated UVM bins. Additional directed instruction workloads and future pipeline resource/fault injection should close the remaining integration goals. None of these bins has been removed or reclassified to present the milestone as full verification closure.
