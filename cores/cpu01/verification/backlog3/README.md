# CPU1 arithmetic, branch, bus and reduced formal qualification

This batch closes the original CPU01-V001, V003, V009, G005 and G008 obligations.
It uses the complete CPU1 implementation at reset PC zero. No production RTL is
changed. Root-owned `inherited` and `mandatory` evidence is separate and is not
included in this runner's source manifest or closure count.

## Executed finite products

| Domain | Product | Cells per schedule |
|---|---|---:|
| Register ALU | All 10 operations × 12 first-operand patterns × 12 second-operand patterns × zero/nonzero destination | 2,880 |
| Immediate ALU | All 9 operations × 12 first-operand patterns × 8 immediate/shift patterns × zero/nonzero destination | 1,728 |
| Conditional branch | All 6 conditions × 12 first-operand patterns × 12 second-operand patterns × positive/negative displacement × aligned/misaligned target | 3,456 |
| Request/response channel | Fetch read, data read, data write × acceptance delays 0/1/3/31 × response delays 0/1/3/31 | 48 |

There are 8,112 distinct scenario cells and 40,560 complete retirement/GPR-bank
comparisons per execution. The first two executions use immediate and three-cycle
acceptance/response schedules for the arithmetic and branch programs. The channel
product then varies the two delays independently in each execution. Each run
observes 32 data transactions and 864 taken, misaligned branch traps. A third
unmodified execution repeats all 8,112 cells after negative controls.

The 12 register patterns include zero, one, all ones, signed minimum/maximum,
both extrema's neighbors, 31, 32, and complementary 16-bit boundary masks.
Immediate arithmetic covers -2048, -1, 0, 1, 2, 1023, 2046 and 2047. Immediate
shifts cover 0, 1, 7, 8, 15, 16, 30 and 31. Register shifts also test masking of
large and negative second operands. Addition/subtraction wrap naturally at XLEN.
Each branch line records its actual outcome and the signed/unsigned comparison
disagreement; the portable Python reducer independently recomputes both values.
Both reachable outcomes occur for every branch kind. Fetch writes are excluded
because this core's instruction channel only reads. Immediate completion means
the first response-ready cycle after acceptance, not a response before ownership.

`contract_tb.sv` programs registers using real LUI/ADDI instructions, drives only
public request/response handshakes, and independently constructs the complete
expected retirement record. It checks every architectural GPR, request payload,
trap termination, retirement count and data-request count. No DUT state is forced.
Long accepted-store waits therefore exercise a live owner with no duplicate
request or premature retirement, rather than substituting a bus-only model.

## Actual-source formal proofs

Yosys receives the actual package, decoder, ALU and controller. The deterministic
source adapter removes package wildcard imports and qualifies package symbols,
then appends a read-only proof observer and two output ports. It does not replace
any production transition or arithmetic. Check mode regenerates every derivative
byte-for-byte from the production source and observer.

Three temporal-induction results prove the following reset-reachable invariants:

1. **ISA subset and x0.** `x0` is zero, the PC remains aligned, and each successful
   raw-encoded register/immediate arithmetic instruction writes exactly its
   independently computed XLEN result to the retired destination. Every legal
   conditional branch retires with the independently computed next PC, no
   destination write, and the correct taken-misalignment trap decision. The
   observer decodes the instruction bits independently of the production decoder
   and does not use its ALU result or branch predicate.
2. **Ownership and controller safety.** A response-ready state owns exactly one
   accepted request; no second request is accepted while owned; a held request's
   valid bit and complete payload remain stable; a data transaction occurs at
   most once per instruction; retirement requires the current instruction owner.
   The observer remembers the previous state and explicitly checks each allowed
   controller edge. Encoding range alone is not the transition assertion.
3. **Progress under bounded endpoint fairness.** The preceding safety invariants
   and a per-instruction age/rank bound hold when a pending request is accepted
   by its fourth sampled opportunity and an owned response is supplied by its
   fourth sampled opportunity. A live instruction cannot persist without
   retirement beyond the proved phase/age bounds. This is a conditional progress
   result, not an assumption that every unconstrained memory eventually answers.

The ISA and protocol proofs use **no response fairness restriction**. External
response data, errors, request readiness and response valid are otherwise arbitrary.
The core consumes a response only in an owned response-ready state. The teaching
interface's interpretation is one completion per accepted request; an external
memory duplicating a completion later under a new request is not distinguishable
without transaction tags and is not a claimed data-integrity guarantee. The proof
establishes the core's handshake ownership/conservation, not a formal memory
implementation. The fairness assumptions are enabled only for the progress proof
and nonvacuity campaign. Reset PC is the default aligned zero; other parameters
and physical clock/timing closure are outside this proof configuration.

Thirty-two separate SAT queries find reset-reachable witnesses: all six states;
nonzero/zero ALU destinations; taken, untaken and misaligned branches; store/load
requests; a held request, delayed owned response and owned retirement; all 14
reachable controller edges; and the exact request/response fairness antecedents.
The structurally allowed FETCH_REQ-to-HALTED edge would require a misaligned PC;
it is unreachable from this aligned reset under the proved PC invariant and is
not counted as a reachable cover. Each witness is independently solved at depth
8 with reset asserted initially and deasserted thereafter. These covers are
finite reachability evidence. The separate safety/progress results are induction,
not bounded simulation claims.

## Failure, repair and portable archive

Two isolated actual RTL mutations replace ADD with XOR and signed BLT with an
unsigned comparison. Each must fail the independent simulation retirement checker
at the exact `CPU01_B3_RETIRE` signature. Separate observation corruptions test
ALU results and branch next PCs. Formal runs also find counterexamples for both
arithmetic/branch mutations and an illegal FETCH_REQ-to-DATA_RSP transition. The
unmodified baseline then repeats the complete passing simulation matrix. An
unrelated assertion, compile failure or missing finish earns no control credit.

`results.json` records the starting revision, full input hashes, exact compiler
commands and tool identities, binary fingerprints, execution arguments, formal
scripts and their inputs, raw-log hashes and measured cell counts. Rebuilding
uses Verilator 5.054 and Pyosys Yosys 0.71+40. Compiler/tool paths in receipts are
historical provenance; portable check mode requires only Python and the committed
source/log archive. It reconstructs sources/scripts and reparses every product,
formal completion and control. The 8,150 defined evidence cells comprise 8,112
simulation cells, three induction results, 32 nonvacuity covers and three formal
counterexamples. This does not count a generated or unexecuted cell as a hit.

```sh
python3 cores/cpu01/verification/backlog3/run.py run \
  --verilator /path/to/verilator --yosys-pythonpath /path/to/pyosys-parent
python3 cores/cpu01/verification/backlog3/run.py check
python3 cores/cpu01/verification/backlog3/test_archive.py
```

The archive self-test deletes and duplicates cells, corrupts outcome annotations,
changes sources/commands/identities, drops formal witnesses and replaces exact
negative failures with unrelated errors. These checks do not broaden the stated
formal subset into a complete ISA, physical, or whole-stage certification.
