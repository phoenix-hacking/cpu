# CPU7 executable scenario mapping

The [implementation contract](contract.md) defines the executable milestone. The [graduation plan](../verification.md) is broader: a named scenario exercised below does not imply every requested cross, formal obligation or inherited OS milestone has closed.

## Unit suite

`tb/cpu07_unit_tb.sv` compares pairing against independently enumerated operand/function expectations and predictor state against an integer-table/queue reference. It does not reuse the RTL's pairing decoder or RAS update function.

The directed unit campaign contains 381,452 pairing checks and 48 RISC-V call/return hint checks. It retains the original 119,308 template/register/function checks and adds the exact interaction cross below. It compares all exposed predictor debug fields on every predictor clock and checks lookup results against independently maintained tables and RAS contents. Its predictor stimulus accepts 498 lookups, resolves 495, cancels two and cold-resets one unresolved context. Four stale resolution attempts must have no state effect. The campaign includes one further initial reset.

The new pairing-priority cross checks **262,144 distinct cells**: 32 older instruction templates × 32 younger templates × eight register relations × four valid masks × four fault masks × available/unavailable resource. The templates contain all 30 supported simple ALU encodings plus representative serialized load and jump classes. Relations cover independent operands, rs1 RAW, rs2 RAW, WAW, both-source RAW, simultaneous RAW/WAW, WAR, and x0. The reference derives legality from template identity and source-use tables; it never calls the DUT decoder. Each cell is recorded only after checking both the actual reason and pair output. Every cell and every reason must be observed, and the manifest requires the exact cell count. This catches priority errors that isolated fault/resource tests cannot expose, such as a port stall hiding an older fault or a missing older lane permitting a younger instruction.

These are unit-interface obligations. The integrated CPU7 port ties fault inputs low and resource availability high, as documented below; unit cells do not become synthetic integrated covergroup hits. Architectural pipeline overlap and unsupported mixed-unit pairing remain separate requirements.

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

The CPU7 manifest now runs the inherited RV64 integer/M/A/C/F/D/CSR/fault corpus and actual M/S/U coherent two-hart program on `cpu07_core`/`cpu07_soc` themselves. Keep the deeper CPU5 arithmetic/translation and CPU6 protocol units in the regression dependency chain as well. The CPU7 standalone interpreter intentionally covers its generated integer/control programs, not all legal RV64 instructions. UVM execution, coverage measurements and checker-negative evidence are recorded separately in the maintained validation report after their campaigns run.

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

Functional covergroups record workload, width, prediction mode, active-hart count, retirement lane, instruction length and class, fetch-word straddling, trap status, saved predictor index/history, BTB hit, predicted direction, RAS depth, pairing reason and interrupted reset. The mixed-length scenario also requires exactly 48 retired word-straddling instructions per active hart. All reachable integrated goals remain ordinary bins. Fault/resource reason values whose inputs are statically tied off are prohibited by illegal bins and an explicit checker fatal, with their separate exhaustive unit evidence retained below.

### Checker-negative experiments

| Test | Injected monitor corruption | Required fatal ID |
|---|---|---|
| `cpu07_mutation_test` | Increment the first younger retirement's order number | `CPU07_DIFF` |
| `cpu07_saved_history_mutation_test` | Change the first accepted lookup's saved direction index | `CPU07_PREDICTOR_CONTEXT` |

Both use UVM factory overrides of the passive monitor. The hardware and reference expectation remain unchanged. The runner accepts a negative experiment only when the exact declared fatal occurs; an unrelated failure, an unexpected pass or reaching `CPU07_MUTATION_MISSED` fails the campaign. Negative runs do not contribute positive coverage.

### Deliberately wrong RTL prediction

`make predictor-mutation CPU=7` compiles two separate copies of the complete CPU7 standalone system. The second build replaces only the predictor's chosen next PC with `lookup_fallthrough_i + 64`; all production RTL and the independent architectural/coherence checkers remain unchanged. Both binaries execute the full 36-case campaign with the same per-case program seeds and no memory stalls. This target is a prerequisite of CPU7's canonical `make regress`.

The optional `+ARCH_TRACE=<prefix>` observer writes separate streams for each hart. Every event is recorded after the independent instruction and store-ownership checks. Meaningful retirement fields remain exact; unused destination payloads and unused memory bytes are normalized to zero. Per-case final state records include all 32 actual GPRs, compared with the independent model, and every exposed CSR except `mcycle`. `minstret` remains part of the comparison. A separate complete coherent-byte snapshot includes dirty cache data rather than assuming backing RAM is up to date.

The Python runner compares the actual files byte for byte, including all 72 per-case/hart streams and all 36 complete coherent-memory snapshots. The observer also tracks each accepted predicted PC to its real resolution, requires the recovery signal on every wrong next PC, and reconciles those observations with the RTL recovery counters. Every prediction-enabled mutant case must exhibit additional real recovery over its clean counterpart. Pairing, cycle counts and the interleaving of the two harts may change; neither may change the per-hart committed results.

`build/cpu07/results/wrong-predictor.json` binds the original source snapshot, exact mutation bytes, compiler/run commands, binaries, logs, per-case observations and transcript hashes. A failed build, a checker failure, a missing case or a semantic mismatch gives no experiment credit. `tools/report-checker-negatives.py --cpu 7` validates these retained artifacts and the exact saved-history UVM rejection before recording the two mandatory checker experiments. The requirements row remains open until this evidence passes; the experiment does not establish the remaining overlap, cross-product or formal obligations.

The positive marker is `UVM_INFO ... [CPU07_CHECKED]` followed by `programs`, `completed`, `reset_epochs`, `events`, `pairs`, `straddles`, `predictions`, `predictor_checks` and `coherence_checks`. The manifest binds the executable, source inputs, exact command, log and coverage file before a report can be generated. See the [shared verification workflow](../../../verification/README.md) for tool pinning and the evidence contract.

### Integrated coverage applicability and directed closure

The prior campaign measured 86/98 ordinary bins. This revision adds real instruction streams for the nine reachable missing predictor states: a de Bruijn conditional-outcome sequence visits every four-bit history, and nested architectural calls visit RAS depths zero through eight and overflow while preserving return links in ordinary registers. These programs pass through the actual fetch/predict/execute/retire path and the independent predictor and architectural checkers. They do not directly assign predictor state or synthesize coverage samples.

The other three prior goals are impossible on this integrated port wiring. `cpu07_core` passes constant zero to both pairing fault inputs and constant one to `resources_ready_i`. The resulting applicability decision was reviewed against those RTL connections and the raw reason observation, not inferred from lack of coverage.

| Reason | Integrated classification | Separate unit evidence |
|---|---|---|
| 0 accept; 1 missing; 4 class; 5 RAW; 6 WAW | Ordinary reachable bins, all remain required | Independently enumerated pairing model |
| 2 older fault; 3 younger fault; 7 resource unavailable | Illegal at this integrated boundary; `CPU07_PAIR_REASON` is fatal if any appears | Explicit fault/resource inputs exercised among all eight unit rejection/acceptance reasons |
| 8–15 | Invalid enumeration; illegal and fatal | No defined legal pairing reason |

This changes the ordinary denominator from 98 to 95 and adds eleven illegal bins. It does not count a unit observation as an integrated covergroup hit. The current source-bound validation report supplies the measured hit count, and every illegal bin must remain zero. A future integration that makes fault/resource inputs dynamic must restore the corresponding reachable goals and add actual stimulus.

The [requirements ledger](requirements.json) retains the original pairing, recovery, predictor and inherited-platform interactions. Full cross/formal/OS closure is separate from closing the defined integrated bins.

## Inherited behavior on the actual CPU7 implementation

`cpu07_inherited_tb.sv` executes all 23 inherited RV64 program selections, including the independently sourced FP flag cases, through a CPU7 core with the normal two-lane retirement stream. The independent RV64 interpreter checks both lanes in order; a separate memory agent checks accepted core/external transfers and physical writebacks.

Before each cold reset, this bench also compares all 32 actual GPRs and 32 FP registers, the exposed non-cycle CSR state (including `minstret`), and every byte in every resident L2 line against the independent architectural model. These checks catch an unreported final register or dirty-cache write even when the generated program never reads it again. Exact per-profile counts, all five FP rounding selections, all six terminal-fault selections, and 23 expected terminal traps are mandatory. The separate `inherited-final-cache-mutation` run corrupts one observed dirty byte; the unchanged final-memory checker must reject it with `CPU07_INHERITED_FINAL_CACHE` before a completion marker can appear.

`cpu07_smp_inherited_tb.sv` runs the real M/S/U program on `cpu07_soc`: both harts execute coherent AMOs, translation, privilege transitions, a machine software IPI, acknowledged remote SFENCE.VMA/FENCE.I and old/new data/code signatures. Each hart has an independent architecture model and per-hart memory-retirement tickets; a separate global coherence ledger checks serialized data and permissions. The CPU7 wrapper does not expose independent hart reset, so that unsupported operation is not inferred from CPU6's reset tests.

Each tier runs four timing/seed configurations, a one-lane/prediction-disabled baseline and a bimodal-prediction configuration. These runs belong to CPU7's own manifest and evidence; passing a CPU5 or CPU6 instance is no longer used as a substitute for this integration evidence. The larger overlapping-pipeline and mixed-lane graduation requirements remain open architecture work.
