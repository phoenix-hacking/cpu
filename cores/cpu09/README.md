# CPU9 — Tomasulo + ROB

**Independent build** · `make local-lint` · `make local-hardware` · `make local-fast` · `make local-uvm`

[Build and verification notes](../../docs/standalone.md) distinguish the current source checks from the earlier qualification records.

**Current qualification:** all 21 original requirements are checked, with zero opens. The [graduation qualification](verification/backlog7/graduation/qualification.json) binds all twelve mandatory scenarios, 57/57 native UVM bins, the complete reduced formal gate (G008), two-hart OpenSBI/Linux (G009), and all ten original G007 clauses. See the [assessment](verification/backlog7/graduation/assessment.md) and [current publication](../../verification/cpu09-completion/README.md). This closes the declared finite curriculum contract; the documented geometry, fairness and lifetime limits remain explicit.

Run `make graduation CPU=9` from the repository root to validate the committed archives without rebuilding or booting again. `make cpu09-completion-check` also verifies the preserved historical publication and current requirement counts.

**Implementation:** SystemVerilog Tomasulo backend with speculative values in the reorder buffer, connected to the processor frontend and separate CPU9 core/SMP wrappers. The [backend evidence](verification/backend.md) and [earlier validation report](validation.md) retain the executed simulation campaigns. The [verification plan](verification.md) and [implementation contract](verification/contract.md) are preserved historical inputs; the current requirement ledger and publication record identify subsequent closures. The [manifest](verification/sources.json) defines the reproducible campaign.

Prerequisite: [CPU8](../cpu08/README.md). Next: [CPU10](../cpu10/README.md).

## Replace register names with producer identities

CPU8 permits only one outstanding writer to an architectural register. CPU9
permits multiple versions by assigning each producer a unique lifetime token.
A waiting instruction retains either a captured operand value or the identity
of the older producer it needs. A broadcast carries that identity with its
value. It can satisfy only consumers of that specific dynamic instruction.

The architectural register file still changes in program order. Completed
results wait in the ROB until their instructions reach the head. The producer
map names the newest outstanding writer, while already dispatched consumers
keep the identity they captured earlier.

| Stage | Name tracking | Speculative result storage | Remaining limitation |
|---|---|---|---|
| CPU8 | One pending writer per architectural destination | Ordered completion entry | A second writer waits even when it has no true data dependence |
| CPU9 | Multiple writers identified by ROB lifetime tokens | ROB entry | Holding and broadcasting values in the ROB increases its storage and wiring work |
| CPU10 | Architectural names map to physical registers | Separate physical register file | Physical registers must be reclaimed according to their actual lifetime |

This stage's reservation stations are the operand/readiness fields attached to
ROB entries. There is no separate physical register file. Integer and FP maps
are distinct: integer x0 is constant, while FP f0 is writable.

## Follow four instructions all the way to retirement

Initialize x1=6, x2=7, x3=4 and x4=10:

```asm
mul  x5, x1, x2      # A: 42, deliberately slow
add  x6, x5, x3      # B: consumes A, produces 46
addi x5, x0, 99      # C: new x5 version
sub  x7, x5, x4      # D: consumes C, produces 89
```

A becomes the mapped producer of x5. B captures A's identity. C then replaces
the map entry for x5, and D captures C's identity. If C completes first, its
broadcast wakes D; B still needs A. The WAW relationship between A and C and
the WAR relationship between B and C no longer force execution ordering. The
actual data dependences A→B and C→D remain.

When A retires, architectural x5 becomes 42. The map still names C, so A must
not clear it. When C retires, architectural x5 becomes 99. The final state is
x5=99, x6=46 and x7=89. The unit campaign checks these distinct values and
requires a younger writer to remain mapped while its older writer retires.

Dual dispatch applies the same rule within a bundle: lane 1 sees the map after
accepted lane 0. If only one ROB entry is free, the backend accepts lane 0 and
holds lane 1. It never allocates the second lane alone.

## Readiness, issue and result delivery are separate events

The default backend has eight ROB entries, two ALU request lanes, and one lane
each for multiply/divide, FP and serialized memory/CSR service. Each ROB entry
retains up to three source values or identities, accommodating FP operations
with three sources.

The selector chooses old ready instructions and reserves a held request. A
receiver can accept that request later; its operands, operation and lifetime
token stay stable while blocked. Available ALU ports receive work before
already busy ports are given another reservation. This avoids binding a ready
branch behind a busy ALU when the other compatible ALU can accept it.

Five result producers share one round-robin common bus. A unit that loses
arbitration holds its result. A matching source captures both value and
readiness. Dispatch on the broadcast edge sees the newly completed ROB value;
dispatch after completion sees its durable copy; dispatch on the retirement
edge sees the updated committed value. The unit suite exercises all three
boundaries explicitly.

The [original Tomasulo paper](https://ieeexplore.ieee.org/abstract/document/5392028)
provides the historical context for tagged operands and broadcasting. The
precise ROB and RISC-V behavior here are course design choices, not a replica
of that historical processor. [BOOM's ROB documentation](https://docs.boom-core.org/en/latest/sections/reorder-buffer.html)
is a useful modern comparison for retirement, while its normal value storage
uses a separate physical register file.

## Recover without losing older work

An incorrectly predicted control transfer redirects as soon as its result is
accepted. The backend keeps that branch and every older instruction, removes
younger entries, and reconstructs both producer maps in surviving program
order. This is a bounded ordered scan, not a checkpoint or constant-time
recovery mechanism. A later resolution of an older branch can discard a
younger branch's previously recovered path.

Each allocation gets a nonzero 64-bit lifetime token independent of the
circular ROB index. Redirects do not reset the token sequence. An old multiply
can therefore return after its ROB slot has another owner without changing
that owner's value. A response must match a live accepted incomplete producer
before it may write back. The unit campaign deliberately creates that physical
slot reuse and checks the new owner remains intact.

Retirement consumes up to two completed oldest instructions. A fault or serial
instruction retires alone. Faults wait until the head, suppress their own
destination and FP flag effects, and remove younger work. Memory, atomics,
MMIO and CSR service issue only at the oldest instruction, so this stage has
no speculative LSQ or memory dependence predictor. Younger arithmetic can
still execute around that head operation's latency.

The processor uses backend-owned recovery. A standalone external `flush_i`
requires no accepted unretired head serial transaction; the backend asserts
that precondition. Reset jointly clears backend, functional units and external
transaction ownership. It does not promise that a warm backend-only reset can
erase an already visible memory effect.

## Find the implementation and run the checks

| File | What to study |
|---|---|
| [cpu09_backend.sv](rtl/cpu09_backend.sv) | ROB data, maps, captured operands, arbitration, retirement and recovery |
| [cpu09_core.sv](rtl/cpu09_core.sv) | CPU9 backend connected to the shared frontend/execution boundary |
| [cpu09_smp.sv](rtl/cpu09_smp.sv) | Separate CPU9 two-hart coherent platform wrapper |
| [cpu09_backend_unit_tb.sv](tb/cpu09_backend_unit_tb.sv) | Independent dynamic-version model, variable-latency units and all twelve requirement families |
| [cpu09_backend_tiny_tb.sv](tb/cpu09_backend_tiny_tb.sv) | The same campaign with four ROB entries |
| [Backend contract and evidence](verification/backend.md) | Exact event ordering, requirement mapping, observed counts and checker-negative modes |
| [Shared frontend contract](../cpu08/verification/frontend-contract.md) | Fetch, execution, privilege, translation and platform boundaries |

From the repository root, after installing the [pinned toolchain](../../docs/toolchain.md):

```sh
make lint CPU=9 JOBS=1
make unit-test CPU=9 JOBS=1
make inherited-test CPU=9 JOBS=1
make smp-test CPU=9 JOBS=1
make uvm-regress CPU=9 JOBS=1
```

The direct backend preflight passed four- and eight-entry configurations at
seeds 1, 42 and 257. Each run executed all twelve named families, including
nested redirects, an old result reaching its reused slot, four simultaneous
result contenders and a broadcast waking five waiting operands. Unit FP
packets carry opaque values and flags to check ownership; they do not replace
the separate numerical FP oracle. Direct unit results alone do not establish
complete processor/UVM coverage or formal closure.

## Experiments and graduation

Compare the worked repeated-register graph with an equivalent graph using
distinct destination names. Keep program semantics, unit latency and memory
response timing fixed. Observe CPU8's WAW stalls, CPU9's overlapping versions,
ROB occupancy, head blocking and common-bus conflicts. A second result bus is
an optional experiment whose extra comparisons and delivery paths must also
be checked; it cannot shorten a true serial dependence chain by itself.

Explain why C's broadcast cannot wake B, why A's retirement cannot erase C's
map entry, and why an early branch redirect must preserve older unfinished
work. Use the [verification requirements](verification.md) and
[assessment](../../docs/assessment.md) to distinguish executed scenario goals
from unclosed formal or coverage obligations.

The supplied *Instruction Scheduling: Wake-Up and Select* and *ROB Retirement
and Recovery* reports inform this lesson's separation of readiness, selection,
result delivery and commitment. The architecture map preserves CPU9 as the
data-in-ROB step before CPU10's explicit physical registers. Their titles,
extracted-source hashes and stage mappings are recorded in the
[source manifest](../../curriculum/sources.json), with the source-to-technology
connections in the [source guide](../../docs/sources.md).
