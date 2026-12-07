# Coverage and graduation for every unique CPU

Every stage keeps its own `verification/requirements.json` beside its original
verification plan. The matrix preserves each `CPUxx-Vnnn` scenario and its
mandatory interactions. `CPUxx-Gnnn` rows record additional graduation gates.
A later core inherits earlier behavior, but it must execute that behavior on its
own implementation. Passing CPU10 does not establish CPU11 or CPU12 coverage.

## What each result establishes

| Evidence | What it establishes | What remains separate |
|---|---|---|
| Strict RTL lint | The selected elaborated design meets the configured lint gate | Functional correctness, synthesis and timing |
| Independent ISA retirement checks | The executed instructions match the independent architectural model | Untested instructions, timing interactions and memory-order outcomes |
| Ownership and byte-age checks | The observed dynamic owners, versions and physical memory bytes obey the stated contract | Other lifetime and channel interleavings |
| Positive UVM functional bins | The exact declared bins were observed in passing, source-bound runs | Undeclared interactions, proof obligations and platform qualification |
| Checker negatives | A deliberate observation corruption reached its intended checker and exact fatal identifier | Unrelated crashes and other checker blind spots |
| Formal evidence | The recorded properties hold under the supplied assumptions and bound/proof method | Unproved properties and assumptions outside that harness |
| Graduation audit | Every mandatory row and interaction has its required current evidence | Broader claims outside the declared stage contract |

The audit does not convert ordinary-bin percentages into a correctness
percentage. For example, reaching every compressed instruction family is useful
and measurable; it does not by itself establish every compressed instruction
crossed with every fault, redirect, dependency and resource conflict.

## Commands

```sh
make coverage-audit             # Preserve all 28 stages and report their status
make qualification CPU=11 JOBS=1 # Execute and bind the complete finite contract
make qualification CPU=12 JOBS=1
make graduation CPU=11          # Revalidate current evidence for every obligation
make graduation CPU=12
python3 tools/coverage-audit.py --cpu 11 --cpu 12 --validate-evidence \
  --json build/requirements.json
python3 tools/test-coverage-audit.py
```

`coverage-audit` validates the requirement schema and original scenario inventory from a clean checkout. `--validate-evidence` additionally checks the available current-source evidence. `graduation` is a strict gate: an open requirement, missing raw execution product or stale certificate blocks completion. CPU11 and CPU12 graduation also reruns the complete evidence recomputation, including canonical commands, raw positive coverage, exact finite witnesses and their stage-specific formal or measurement gates.

The CPU11/CPU12 CI jobs execute the full canonical campaigns, regenerate the reports and certificates, bind requirement rows only after every gate passes, and require `make graduation`. CI archives the underlying results and coverage together with formal models/logs/witnesses where applicable. Other stages retain their explicitly reported status; a successful simulation job alone does not promote them to complete.

## Evidence rules

A behavioral requirement cannot be checked merely because source files exist.
A passing run is identified by its `.log.run.json` provenance sidecar, which
binds the executable, source inputs, command, log, runner and positive coverage
database. Checker-negative evidence explicitly requires `expected_failure` and
the runner validates the intended fatal identifier.

Every mandatory interaction needs an enumerated set of legal cells and a
source-bound record showing a positive count for each cell. The matrix links
that record through `interaction_evidence`; a handwritten list of hit cells is
insufficient. Assertions, formal results and coverage evidence also need
source hashes and a passing record. Source-only evidence is accepted for an
explicitly documentary graduation gate, such as a written implementation
contract.

A `not_applicable` row requires a concrete reason, supporting evidence, and a
mapping to verification of the underlying behavior. A configured tie-off may
make an integrated coverpoint unreachable while its independently testable
unit behavior remains mandatory. Missing implementation behavior is an open
architecture requirement, not an exclusion.

## CPU11 and CPU12 additions

CPU11 uses three waiting policies over the same exact physical-address and
byte-age safety rules. The suite compares architectural behavior under
conservative waiting, blind speculation and Store Sets. Loads, stores,
translations, execution completions, recoveries and retirement each carry a
dynamic token. A memory violation includes the offending load in recovery and
removes its contaminated descendants before they can retire.

CPU12 adds a separate fetch metadata ledger. Decoding creates a queued owner;
dispatch transfers that owner into the backend; commit marks it irrevocable;
the registered retirement observation releases it. Recovery removes only the
appropriate uncommitted suffix. An FTQ entry cannot be freed while any queued,
backend or committed-but-not-yet-observed consumer remains. Refill and late
prediction ownership include the allocation generation.

The standalone unit suites test reduced resource configurations and artificial
collision timing. Full-core suites use actual instruction bytes, the independent
SystemVerilog ISA model, and the inherited coherent software. Those layers
answer different questions and both remain required.

## Completion scope and metadata

CPU11 has 15 checked applicable rows and one original optional exclusion; CPU12 has all 17 rows checked. Their [qualification method](cpu11-cpu12-qualification.md) preserves the original baseline runs and acceptance contracts, requires the original UVM coverage sources, and validates each positive matrix run independently. CPU11's bounded proof gate and CPU12's inherited/measurement gates remain distinct from ordinary-bin closure.

A finite `graduation_status: checked` records that these declared obligations passed. The curriculum's broader `verification_closure: not_claimed` remains unchanged: arbitrary-program correctness, unbounded proof, external certification, OS boot and physical signoff need their own evidence.
