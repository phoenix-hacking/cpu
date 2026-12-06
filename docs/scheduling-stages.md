# CPU8 → CPU9 → CPU10: scheduling, versions and value lifetime

CPU8 lets independent instructions execute around an unfinished older
instruction. CPU9 removes the restriction that only one pending instruction
may write a particular architectural register. CPU10 gives the resulting
versions explicit physical storage and makes safe reclamation part of the
processor's state machine. All three preserve the same RISC-V architectural
contract and retire instructions in order.

These are three different mechanisms to inspect, even when they produce the
same program result. The canonical architecture map assigns the progression
as scoreboard scheduling, Tomasulo plus a ROB, and explicit physical-register
renaming. Its scheduler, retirement, rename and operand-delivery reports
explain why each transition exists. The source guide distinguishes those
mechanism reports from normative ISA requirements and measured hardware
results. [S1–S5](#source-reading)

## What changes at each stage

| Question | CPU8: scoreboard | CPU9: tagged ROB values | CPU10: explicit PRFs |
| --- | --- | --- | --- |
| Which writer owns an architectural destination? | At most one pending writer reserves each integer or FP name. | A speculative map names the youngest pending producer token. Multiple writers may coexist. | A speculative map names the newest physical destination. Multiple physical versions may coexist. |
| What does a waiting source remember? | Its unique older producer token, or a captured committed value. | The exact older producer token selected at dispatch, or a captured committed value. | A physical source identity plus its producer lifetime token. |
| Where does an uncommitted result live? | In its ordered completion entry; consumers can capture forwarded data. | In its ROB entry; reservation state captures ready values. | In the integer or FP PRF. ROB result metadata deliberately does not retain a second value copy. |
| What changes at retirement? | Copy the completed value into the architectural register file. | Copy the selected ROB value into the architectural register file. | Advance the committed map to the instruction's physical destination. |
| What does branch recovery repair? | Surviving completion entries and architectural writer reservations. | Surviving ROB entries and the map to their newest producer tokens. | Surviving ROB entries, speculative maps and physical ownership/free state. |
| What new limit should the learner look for? | WAW stalls even when a younger operation is otherwise independent. | Result-bus, scheduling-window and operand-capture pressure. | Physical-register capacity, read/write connectivity and reclamation correctness. |

Read the actual transitions in
[cpu08_backend.sv](../cores/cpu08/rtl/cpu08_backend.sv),
[cpu09_backend.sv](../cores/cpu09/rtl/cpu09_backend.sv) and
[cpu10_backend.sv](../cores/cpu10/rtl/cpu10_backend.sv). CPU9 combines its
reservation information and ROB bookkeeping in auditable entries; it does
not require a separate source file for every textbook box. CPU10's
`integer_data_q` and `fp_data_q` are the speculative value stores, while its
ROB retains completion, fault, memory and destination metadata.

The default platform keeps an eight-entry window, two ALU lanes, one genuine
iterative multiply/divide unit, one buffered FP unit and one serial-service
lane. Dispatch accepts up to two instructions; the frontend decodes at most
one instruction per cycle and can dispatch a buffered pair. A single fair
common result bus accepts one completed result per cycle. These widths refer
to different boundaries, so the number of ALUs alone does not determine IPC.
The [shared frontend contract](../cores/cpu08/verification/frontend-contract.md)
and [execution boundary](../cores/cpu08/verification/backend-interface.md)
define the implemented limits.

## Start with the four events in an instruction's life

**Dispatch** gives an instruction a place in the window and resolves the
identities of its inputs. **Issue acceptance** transfers an immutable request
to a compatible execution unit. **Result acceptance** makes that unit's result
durable and available to consumers. **Retirement** advances architectural
state in program order. A completed result can wait behind an older divide;
a ready instruction can wait for an occupied port; a finished unit can wait
for the common result bus. Each wait has a different cause. [S2, S3](#source-reading)

In this implementation, accepted results become eligible for retirement on a
later edge. Result arbitration never silently drops a loser: the execution
unit holds its token, data, flags and fault metadata. An issue request that is
already held also keeps its payload until acceptance, unless its owner is
explicitly squashed. This makes timing variation a change in *when* an event
occurs, rather than a change in *which* instruction the event belongs to.
See [cpu08_execute_units.sv](../cores/cpu08/rtl/cpu08_execute_units.sv) and the
three backend implementations above.

The stages use nonzero 64-bit lifetime tokens. A ring position can wrap and be
reused while a killed divide still exists in a unit. That old result must be
consumed without completing the new occupant of the position. A physical
register index presents the same identity problem. Tokens distinguish these
lifetimes; they do not make overwritten value bits recoverable. Supported
execution asserts before token exhaustion rather than permitting silent
identity wrap. [Execution contract](../cores/cpu08/verification/backend-interface.md)

## Walk the same program through all three machines

The `versions()` fixture in
[cpu08_program_pkg.sv](../cores/cpu08/tb/cpu08_program_pkg.sv) repeats the
following pattern. This table shows its first iteration, after initialization
sets `x1=733` and `x2=7`.

| Instruction | Operation | Required inputs | Result |
| --- | --- | --- | --- |
| I0 | `div x10, x1, x2` | The initialized x1 and x2 | x10 = 104 |
| I1 | `addi x5, x0, 3` | Constant zero | First x5 version = 3 |
| I2 | `addi x6, x5, 4` | I1's x5 version | x6 = 7 |
| I3 | `addi x1, x0, 100` | Constant zero | New x1 version = 100 |
| I4 | `addi x5, x0, 23` | Constant zero | Second x5 version = 23 |
| I5 | `add x7, x6, x5` | I2 and I4 | x7 = 30 |
| I6 | `add x11, x7, x10` | I5 and I0 | x11 = 134 |

I2's dependence on I1 is a true read-after-write dependency: no scheduler can
supply the correct x5 value before it exists. I4's reuse of the name x5 is a
write-after-write naming constraint. I3's overwrite of x1 must not change the
older divide's input, even if I3 executes before that divide finishes. The
report distinction between true data dependencies and name dependencies is
the reason to examine these particular instructions. [S2, S4](#source-reading)

### CPU8: overlap work, retain one writer reservation

CPU8 can issue I1, I2 and I3 while the divide runs, once their own dependencies
are ready. Captured source identities and values protect I0's old x1 and I2's
first x5. This educational scoreboard handles WAR through precise operand
capture and ordered architectural updates; it is not a literal reproduction
of every historical scoreboard's read/write interlock.

I4 encounters the remaining limitation. I1 owns the x5 writer reservation
until I1 retires, even after its result is available to I2. The older divide
holds up that retirement. I4 therefore stalls dispatch despite having no
true input dependency on the divide. Releasing the reservation merely because
I1 completed would admit two writers into a design whose naming rules allow
only one. Removing that stall requires changing the naming contract.
[CPU8 implemented contract](../cores/cpu08/verification/contract.md)

### CPU9: make the versions distinguishable

CPU9 assigns separate producer tokens to I1 and I4. At I2's dispatch, its x5
source captures I1's token. I4 subsequently changes the speculative x5 map to
its own token. I5 captures that newer token. Updating the current map does
not rewrite I2's previously captured source.

When I1 broadcasts its result, only sources waiting for I1 become ready. I4
can independently produce its result, and I5 uses that second value. The ROB
still retires I0 through I6 in order. Naming removes the false dependency;
ordered retirement supplies the precise architectural boundary. These are
separate responsibilities, which is why Tomasulo-style scheduling must not
be treated as synonymous with a modern precise-state ROB.
[S2–S4](#source-reading), [CPU9 backend](../cores/cpu09/rtl/cpu09_backend.sv)

### CPU10: retain the versions in physical storage

CPU10 makes the same dependence graph explicit in storage. Suppose I1 receives
physical destination `p40` and I4 receives `p41`. I2 records `p40`; I5 records
`p41`. Those example indices illustrate ownership; the allocator chooses the
actual free indices at runtime.

A result writes its own physical destination and clears that owner's busy
state. Retirement changes the committed mapping rather than copying the
result from a value-holding ROB into another architectural array. The
architectural debug snapshot is reconstructed through committed maps. The
teaching change is value placement and lifetime management, not a promise
that this small configuration always runs faster than CPU9.
[S4, S5](#source-reading), [CPU10 backend](../cores/cpu10/rtl/cpu10_backend.sv)

## Prove when a physical register may become free

Take an initially committed x1 mapping `p5`. A writes x1 into `p40`; B reads
that version; C writes x1 into `p41`. The speculative map can point at `p41`
while B still needs `p40`. Completion of C does not end B's ownership claim.
When A commits, the committed map advances to `p40`. When C commits, all
instructions older than C, including B, have retired; then the overwritten
physical version can be reclaimed under the ordinary non-aliased policy.
The rename/lifetime report uses this distinction between newest mapping and
last safe use as its central correctness problem. [S4](#source-reading)

CPU10 implements a directly inspectable ownership reconstruction. It starts
with committed maps, walks surviving ROB entries in age order, and retains
every committed or surviving destination. It rebuilds speculative maps and
free bitmaps from that set. A source produced by an unretired instruction is
protected by the surviving writer; after that writer retires, the committed
mapping protects it until the later overwriter can retire. In-order retirement
provides the safety argument for this non-aliased design.
[CPU10 recovery and free-state logic](../cores/cpu10/rtl/cpu10_backend.sv)

This reconstruction also handles a younger branch redirect followed by an
older branch redirect. Recovery preserves the appropriate surviving prefix;
it does not blindly restore a committed map while retaining consumers of
older speculative versions. Nor does it restore a stale free-list snapshot
that could lose a register freed after the snapshot was taken. The current
implementation spends a combinational scan on clarity. Per-branch checkpoint
RAM, faster restoration and scalable free-list machinery remain further
implementation work, with the same ownership invariant. [S3, S4](#source-reading)

Move elimination, physical aliasing, early release and speculative replay
would add owners or change the proof. They cannot be introduced safely by
changing only an allocation counter. A future lesson must identify every
possible reader and recovery reference before declaring a physical slot free.
[S4, S5](#source-reading)

## Recover execution without corrupting committed state

The `recovery()` fixture makes a branch wait for a genuine divide, places
arithmetic and a store on its fall-through path, and then takes the branch.
A separate loop revisits the same static branch PC. These cases distinguish
execution age, dynamic identity and instruction address. A branch's accepted
result can redirect fetch and kill younger instructions before the branch
itself retires. Older work and the branch survive. The frontend drains an
already accepted wrong-path fetch and rejects its data using a fetch epoch.
[Program fixture](../cores/cpu08/tb/cpu08_program_pkg.sv),
[frontend](../cores/cpu08/rtl/cpu08_frontend.sv)

An exception follows a different timing rule. In `precise_fault()`, an older
divide precedes a misaligned load, then younger ready arithmetic and a store.
The fault is recorded, but its trap becomes architectural only after the
older divide has retired and the fault reaches the head. Younger completed
register values and FP flags must not commit. The younger store must never
receive serial-service authorization. RISC-V integer division by zero is not
used as the fault: the M extension specifies a result for that case.
[S3](#source-reading), [source corrections](sources.md#adaptations-and-corrections)

Memory remains conservative throughout these stages. The oldest instruction
may obtain serial service; younger arithmetic may run around the resulting
latency, but younger memory operations do not pass it. A head store can become
externally visible shortly before its retirement trace because the service
has already become irrevocable. Thus a checker must associate memory effects
with the accepted head owner and then verify that owner's retirement; it must
not equate global memory order with the later time at which two harts emit
retirement traces. The shared frontend contract and CPU6 coherent ledger state
this implemented boundary.
[Frontend contract](../cores/cpu08/verification/frontend-contract.md),
[two-hart checker](../cores/cpu08/tb/cpu08_smp_inherited_tb.sv)

## Use each verification layer for the question it can answer

The standalone backend tests create synthetic unit responses to isolate
naming, age, backpressure, ring reuse, selective recovery and resource
conservation. They are valuable precisely because a failing ownership
invariant does not depend on a long instruction program reaching a rare
condition. Synthetic arithmetic values do not establish ISA arithmetic
correctness.

The complete-core tests fetch real bytes. Their independent SV reference
model decodes and executes retired instructions, checks ordered state and
memory events, and uses the bounded FP golden corpus for numerical checking.
The dedicated iterative-MDU test uses independent wide SV arithmetic for
signed/high/word products, division, remainder, corner values and protocol
lifetimes. The inherited two-hart program exercises M/S/U privilege, Sv39,
coherent atomics, remote translation/code updates and an IPI on each stage's
actual SMP wrapper.
[Core tests](../cores/cpu08/tb/cpu08_tb.sv),
[ISA inheritance](../cores/cpu08/tb/cpu08_inherited_tb.sv),
[MDU oracle](../cores/cpu08/tb/cpu08_execute_unit_tb.sv),
[SMP program](../cores/cpu08/tb/cpu08_smp_inherited_tb.sv)

The UVM environment adds constrained program transactions, randomized memory
latency and retirement backpressure, a monitor, an independent dependency
ledger, architectural checking, covergroups and intentional checker
corruptions. Its ledger derives each source from the youngest older live
writer, verifies the captured token/value at issue, rejects duplicate or
stale ownership, and checks in-order retirement separately. At a clock edge,
its observation ordering follows the defined backend transition: old-state
retirement, accepted completion/recovery, accepted issue, then dispatch.
This ordering is part of the verification contract, not incidental simulator
process order.
[UVM package](../cores/cpu08/verification/uvm/cpu08_uvm_pkg.sv)

A passing simulation and a sampled coverpoint answer different questions.
Require evidence that the intended pressure, dependency, recovery or reset
condition occurred. Mutation runs must fail through their intended checker;
a timeout, unrelated fatal or simulator crash does not validate detection.
Use the source-bound manifests and generated validation records to distinguish
executed checks from unclosed coverage and formal goals.
[Verification policy](verification.md), [UVM guide](uvm.md)

## Run an experiment and explain its result

Run the same binaries and response-delay policy on each stage:

```sh
make test CPU=8 SEED=42 MAX_DELAY=7
make test CPU=9 SEED=42 MAX_DELAY=7
make test CPU=10 SEED=42 MAX_DELAY=7

make uvm CPU=8 TEST=cpu08_versions_test SEED=42
make uvm CPU=9 TEST=cpu09_versions_test SEED=42
make uvm CPU=10 TEST=cpu10_versions_test SEED=42
```

Use `unit-test`, `inherited-test`, `smp-test`, `regress`, `coverage` and `report`
with the same CPU selection for the other gates. The ordered source lists,
parameter choices, run seeds, required markers and nonvacuity thresholds live
in each stage's `verification/sources.json`. Full rebuild provenance matters
when any shared frontend, reference model or backend changes.
[CPU8 manifest](../cores/cpu08/verification/sources.json),
[CPU9 manifest](../cores/cpu09/verification/sources.json),
[CPU10 manifest](../cores/cpu10/verification/sources.json)

For `versions`, relate a WAW stall to a specific older writer and explain when
its reservation disappears. For `pressure`, separate a full ROB/window from
physical-register scarcity and from a busy result bus. For `serial_memory`,
identify arithmetic that completes during the oldest memory wait, then show
that no younger memory side effect passed it. For `floating_versions`, follow
f0 as a writable FP register and distinguish it from integer x0. For
`compressed_stream`, connect instruction length and fetch-word straddles to
delivered work rather than blaming the scheduler for a frontend bubble.

Record cycles, retired instructions, out-of-order completions, window
occupancy, WAW waits, result conflicts, register availability and recovery
counts alongside the checked architectural result. Keep the seed, program,
latency policy and configuration with every row. A cycle improvement can be
limited by one result bus, blocking fetch/data service or a small window even
when renaming successfully removes false dependencies. Physical timing, area
and power need separate implementation evidence; they cannot be derived from
these simulation counters. [S2, S5](#source-reading)

## Measured comparison

The canonical `fast` campaign runs the same fourteen scheduling programs on
all three cores. Every row below checks **1,372 architectural events**, **788
bus transactions**, **38 recoveries**, and observed maximum occupancy **8**.
A cell reports **cycles / out-of-order completions**.

| Seed | Maximum added memory delay | CPU8 | CPU9 | CPU10 |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 0 | 11,628 / 634 | 11,610 / 582 | 11,610 / 638 |
| 1 | 7 | 12,985 / 646 | 12,957 / 582 | 12,957 / 638 |
| 42 | 7 | 12,841 / 641 | 12,868 / 582 | 12,868 / 638 |
| 20261205 | 31 | 20,759 / 511 | 20,883 / 489 | 20,883 / 517 |

The zero-added-delay configuration still models clocked requests, cache
behavior and real execution latency. Under randomized delay, the policy and
seed are matched; different request timing can advance the timing generator
differently, so the realized cycle-by-cycle stall traces need not match.
These aggregate results show small, configuration-dependent differences.
CPU9 and CPU10 have identical total cycles in this corpus even though their
value-storage mechanisms and completion patterns differ. Removing a naming
restriction does not remove the frontend, single-result-bus or head-only
memory limits. A larger physical register file is not evidence of a faster
core by itself.

The direct backend experiments establish the mechanism changes more clearly:
CPU9 admits overlapping writers and retains each consumer's captured version;
CPU10 preserves those versions through tiny-PRF exhaustion, old-consumer
protection, free/reallocate/recover lineages and late responses. The matched
full-core results establish architectural agreement and measured behavior,
not a universal speedup. See [CPU8](../cores/cpu08/validation.md),
[CPU9](../cores/cpu09/validation.md) and [CPU10](../cores/cpu10/validation.md)
for the source-bound run records.

The per-stage validation reports are the authority for executed configurations
and measured counters. The table belongs to one matched, source-bound campaign;
it must not mix an earlier backend revision with a later frontend or compare
different programs as if they were the same workload.

## Source reading

The [source guide](sources.md#how-the-sources-shape-the-course),
[source manifest](../curriculum/sources.json) and
[PDF audit](source-pdf-update.md) identify the supplied report bodies and their
provenance. Original third-party PDFs are not mirrored in the repository.
These readings explain mechanisms and history; they do not certify this RTL
or turn the reports' commercial examples into performance targets.

- **S1 — Comprehensive Architecture Map for the 28-CPU RISC-V SystemVerilog
  Curriculum.** Read the CPU8, CPU9 and CPU10 rows and their verification and
  measurement obligations. This determines the sequence. The wider map's Linux
  graduation goals remain distinct from the executable software demonstrations.
- **S2 — Instruction Scheduling Wake-Up and Select in High-Performance CPUs.**
  Read the fundamentals of source readiness, wake-up and selection, followed
  by the historical scoreboard/tag-based progression. Use it to explain why
  an available ALU, a ready operand and an accepted result are different events.
- **S3 — ROB Retirement and Recovery in Out-of-Order Processors**, including the
  revised supplied report. Read completion versus retirement, precise state,
  early branch recovery and exception recovery. Apply the RISC-V corrections
  recorded in [sources.md](sources.md#adaptations-and-corrections).
- **S4 — Register Renaming and Physical Register Lifetime — Topic Three.**
  Read the canonical rename algorithm, the central lifetime invariant,
  conservative reclamation and recovery. Trace a stale destination through
  the actual CPU10 ownership reconstruction before considering early release.
- **S5 — Physical Register Files, Operand Delivery, and Bypass: The Seventh
  Topic.** Read explicit PRF versus data-in-ROB organization, operand
  availability and port/connectivity cost. Use those mechanisms to explain
  why extra register capacity alone does not ensure more throughput.

For historical primary readings, the existing [history guide](history.md)
links Tomasulo and Smith/Pleszkun. The
[pinned ISA source](https://github.com/riscv/riscv-isa-manual/tree/584390d9d872835b1bc45ab9ea946b56db3ad485)
governs observable instruction and trap behavior; the course's source guide
records how a specification change would require a contract and test update.
