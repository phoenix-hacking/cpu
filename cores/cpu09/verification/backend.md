# CPU9: tagged producers and data in the ROB

`cpu09_backend.sv` implements a distinct Tomasulo-style backend behind the
[shared CPU8–CPU10 execution boundary](../../cpu08/verification/backend-interface.md).
The separate frontend supplies decoded instructions and real execution units.
This document describes the backend and its direct unit evidence; the stage
contract and validation record describe complete processor/platform evidence.

## Where the state lives

The default circular ROB has eight entries. Each entry owns the instruction's
PC and architectural context, unique lifetime token, three captured source
values or pending producer identities, issue/completion state, speculative
result value, FP flags, memory observations and exception metadata. Integer
and FP producer maps name the newest outstanding writer. Committed integer and
FP register files change only at retirement. Integer x0 stays zero; FP f0 is
ordinary writable state.

The 64-bit nonzero lifetime token is independent of the circular slot index.
Normal redirects preserve the monotonic token sequence. Reusing a ROB slot
therefore does not reuse its old producer identity. Token exhaustion is an
asserted unsupported boundary; tokens never silently wrap. Joint cold reset
resets both the backend and execution/memory ownership domains.

There are two ALU request lanes and one request lane each for multiply/divide,
FP and serialized service. A ROB entry first reserves a held request register,
then the execution unit accepts it. This distinction keeps the operation,
source values and producer identities stable while the receiver is blocked.
Oldest-ready selection reserves each entry once, even when both ALU lanes are
available. A free accepting port gets a reservation before a busy or just-fired
compatible port, avoiding unnecessary port-binding stalls. Five possible
result producers share one round-robin result bus;
losers retain their result until their own acceptance.

## Rename, broadcast and retirement in one transition

Dispatch accepts a contiguous prefix of zero, one or two instructions. Lane 1
reads the map after lane 0, so it captures a same-bundle producer when required.
Each accepted destination changes only its own namespace's map. Multiple
writers to the same architectural name are permitted.

Retirement uses durable completion state from the previous edge. Up to two
ordinary completed instructions retire in order. Faults and serialized
instructions retire alone. A retirement clears a producer-map entry only if
the map still names that retiring instruction. A younger writer's mapping
survives an older writer's retirement.

The accepted result is then recorded and matched against every waiting source.
A match captures both identity and value. A newly dispatched consumer sees this
transition's completed ROB value or committed register value, preventing lost
wakeup when dispatch coincides with broadcast or retirement. An already
captured source never changes identity when a later writer renames the same
architectural register. Faulting results do not wake value consumers.

### Concrete dependency example

The direct unit campaign initializes x1=6, x2=7, x3=4 and x4=10, then executes:

```asm
mul  x5, x1, x2      # A: 42, deliberately long latency
add  x6, x5, x3      # B: waits for A, produces 46
addi x5, x0, 99      # C: a new x5 version, can finish before A
sub  x7, x5, x4      # D: consumes C, produces 89
```

B keeps A's identity and D keeps C's identity. When A retires, architectural x5
temporarily becomes 42, while the producer map continues to name C. The final
architectural values are x5=99, x6=46 and x7=89. This example removes false name
dependences while retaining the actual data dependences.

## Recovery and side effects

An accepted control result with an incorrect predicted successor redirects
immediately. The branch and all older entries survive; younger entries and
their held requests are removed. Producer maps are rebuilt by walking the
surviving ROB in program order, beginning with the already updated committed
state. This intentionally simple reconstruction has a cost proportional to
the bounded queue size. It is not a constant-time checkpoint implementation.
Nested branches may resolve out of order: a later recovery by an older branch
also removes the previously recovered younger branch and its new-path work.

Already accepted execution requests can return after a squash. A response
must still name a live, accepted, incomplete owner before it may update the
ROB or wake any consumer. Stale responses are accepted and discarded so they
cannot block a unit indefinitely. The unit campaign holds an old multiply
result until its original circular slot contains a new live instruction.

Memory, MMIO and CSR service issues only for the oldest instruction. Younger
arithmetic may execute while that head request waits, but a younger memory
operation cannot pass it. Head faults suppress destination/FP-flag/memory
effects and remove younger work. A context-changing serialized instruction
also blocks dispatch beyond its context boundary.

The optional external `flush_i` has a precondition: there must be no accepted,
unretired head serial transaction. Discarding such an operation could lose an
already visible memory effect. `CPU09_UNSAFE_EXTERNAL_FLUSH` asserts this rule;
processor wrappers use normal backend-owned branch/fault recovery instead.
Reset is joint cold reset, not permission to retain arbitrary old external
transactions while resetting only the register/ROB domain.

## Independent direct unit checking

`cpu09_backend_unit_tb.sv` maintains its own ordered list of dynamic
instructions. It derives source values and youngest-older writers by searching
that list and committed reference state. It never reads DUT maps or stored
operand values to determine an expected result. DUT tokens associate observed
events with independently numbered instructions; they do not define the
reference dependence graph.

The execution-unit BFMs use independently varied delays and hold completed
responses under common-bus congestion. Their scalar arithmetic functions are
testbench-owned. FP-unit packets use deterministic opaque values and flags to
exercise namespace, forwarding, recovery and retirement ownership. Numerical
F/D semantics belong to the separate full-core and FP arithmetic campaigns.

Every offered operand, accepted request, result, retirement and architectural
register snapshot is checked. Source capture is tested on the exact broadcast
edge, after completion and on the retirement edge. Direct state observations
are used only to establish that an old completion reached a physically reused
ROB slot, not as an expected-value oracle.

| Requirement | Executed unit mechanism and nonvacuity check |
|---|---|
| CPU09-V001 | Two x5 writers and consumers; younger result completes first; final values 99/46/89 |
| CPU09-V002 | Consumer dispatch coincides with broadcast, durable completion and retirement; all three counters must be nonzero |
| CPU09-V003 | An older writer retires while a younger map owner survives; conditional-clear observation required |
| CPU09-V004 | One producer wakes at least five waiting source operands, including dual-source matches |
| CPU09-V005 | Four heterogeneous units complete before release; at least four simultaneous result contenders and retained losers |
| CPU09-V006 | Full queue rejects extra work; randomized streams repeatedly wrap the small circular queue |
| CPU09-V007 | One remaining entry accepts exactly one bundle lane; x0, writable f0 and repeated FP versions are checked |
| CPU09-V008 | Younger branch redirects first, older branch redirects later; older pending value survives both recoveries |
| CPU09-V009 | Squashed result returns after its exact old slot has another live owner; new value must remain intact |
| CPU09-V010 | Younger exception waits behind long arithmetic; older effects commit and younger store/FP destination do not |
| CPU09-V011 | Store/load/device service stays at the head while independent arithmetic proceeds; CSR barrier holds dispatch |
| CPU09-V012 | Joint reset during held issue, execution, held result and completed-but-unretired work; fresh execution follows |

`cpu09_backend_tiny_tb.sv` runs the same campaign with four ROB entries. The
default top uses eight entries. These are finite scenario/invariant checks;
formal proof, every interaction cross and all legal parameter sizes remain
separate obligations.

Two checker-negative modes deliberately corrupt observed evidence:

- `+MUTATION=map_clear` removes a captured pending producer identity and must
  fail with `CPU09_MAP_CLEAR`.
- `+MUTATION=stale_value` substitutes an old producer's value into a new owner's
  retirement after the directed physical-slot reuse and must fail with
  `CPU09_STALE_VALUE`.

These are checker-negative experiments, not claims of exhaustive RTL mutation
coverage. A normal pass marker is forbidden for either requested corruption.

## Observed direct-unit preflight

The following development runs completed on 2026-12-06 using the pinned
Verilator 5.054, with timing and assertions enabled. They used the actual
backend RTL and independent unit model described above. These results are
backend preflight evidence; the canonical source-hashed processor/UVM
regression is a separate stage gate.

| ROB entries | Seed | Checks | Allocations | Retirements | Observed queue wraps |
|---|---:|---:|---:|---:|---:|
| 8 | 1 | 177,438 | 597 | 582 | 70 |
| 8 | 42 | 183,885 | 597 | 582 | 70 |
| 8 | 257 | 173,465 | 597 | 582 | 70 |
| 4 | 1 | 185,133 | 589 | 574 | 141 |
| 4 | 42 | 184,570 | 589 | 574 | 141 |
| 4 | 257 | 189,768 | 589 | 574 | 141 |

Every run reached all twelve scenario families, six redirects, two discarded
stale responses including one exact reused-slot encounter, five simultaneously
waiting source operands awakened by one producer, and four simultaneous
result contenders. Each run also observed dual dispatch and dual retirement,
all three source-capture timing boundaries, overlapping integer and FP
versions, held issue requests, result backpressure, full-queue stalls, two
precise traps and fifteen reset epochs. The manifest requires these observations
to be nonzero or to meet explicit minima; a pass marker alone is insufficient.

The eight-entry seed-1 checker-negative runs both exited with status 1:
`map_clear` reported `CPU09_MAP_CLEAR`, and `stale_value` reported
`CPU09_STALE_VALUE`. Neither emitted `CPU09_UNIT_PASS`. The first validates
rejection of a lost producer identity; the second validates rejection of an
old value substituted at a reused owner's retirement. These standalone SV
fatal checks are documented here rather than represented as UVM fatal runs.

## Reproduce the direct unit campaign

The repository's canonical manifest declares the `unit` and `unit-small`
tiers, each at seeds 1, 42 and 257, alongside processor, SMP and UVM tiers.
`make unit-test CPU=9 JOBS=1` selects both backend sizes and the shared
execution-unit campaign. A standalone development invocation is:

```sh
.tools/python/verilator/bin/verilator --binary --timing --assert -j 1 \
  -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
  cores/cpu05/rtl/cpu05_pkg.sv cores/cpu08/rtl/cpu08_pkg.sv \
  cores/cpu09/rtl/cpu09_backend.sv cores/cpu09/tb/cpu09_backend_unit_tb.sv \
  --top-module cpu09_backend_unit_tb --Mdir build/cpu09/unit-direct -o cpu09_unit
build/cpu09/unit-direct/cpu09_unit +SEED=1
```

For the four-entry top, add `cores/cpu09/tb/cpu09_backend_tiny_tb.sv`, select
`--top-module cpu09_backend_tiny_tb`, and use a different output directory.
To reproduce the deliberate checker rejections, run the eight-entry binary
with `+SEED=1 +MUTATION=map_clear` or `+SEED=1 +MUTATION=stale_value`. Expect a
nonzero process exit and the exact corresponding fatal identifier above.

The [CPU9 lesson](../README.md) provides the source-level dependency example.
The supplied *Instruction Scheduling: Wake-Up and Select* and *ROB Retirement
and Recovery* reports inform the distinction between operand readiness,
resource selection, result delivery and architectural retirement. Their
provenance and primary readings are recorded in the
[source guide](../../../docs/sources.md). A width or queue-size choice in this
educational implementation is not a physical timing or commercial-performance
claim.
