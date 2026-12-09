# CPU15 architectural runahead integration

This directory adds `cpu15_runahead_core`, a CPU15-local derivative of the
qualified value-prediction core. It connects an actual ROB-head memory stall to
committed-state checkpointing, a separate RV64 exploration engine, reserved
physical memory capacity, coherent data-cache warming, and architectural retry.
All previously qualified CPU14 and CPU15 source and evidence files remain
unchanged. These new sources require the independent
[wave-three execution evidence](../../verification/wave3/README.md); source code
or successful elaboration alone is not a qualification result.

The original CPU15-V001–V012 and CPU15-G001 requirements remain the full-stage
contract. This is a scoped integrated implementation, not a whole-core formal
proof, general memory-system fairness proof, or CPU15 graduation claim.

## Actual entry boundary

Runahead admission requires all of the following:

- The actual registered ROB head is an issued, incomplete, plain integer `LD`
  with a nonzero destination, a checked naturally aligned cacheable address, a
  four-byte instruction length, and a four-byte-aligned instruction PC.
- The normal service owns an already physically sent data-read transaction to
  that same eight-byte physical word. Instruction fetches cannot be triggers.
- The same eligible head has waited at least `RUNAHEAD_THRESHOLD` cycles, whose
  default is 128. A currently offered authoritative core response suppresses
  entry, including when its consumer is stalled.
- Runahead is enabled, hart is zero, operand delivery is centralized, single-step
  is disabled, privilege is machine mode, `satp` is zero, `MPRV` is clear, and all
  PMP configuration bytes are zero. No interrupt is pending, no value prediction
  is active or draining, and the reset guard permits fresh work.
- The PC is not the outstanding one-shot retry suppressed by the previous
  runahead entry.

The inherited core widths are four and six. Other valid ordinary core
configurations retain the normal path but do not meet this runahead scope.
Compressed instructions remain part of inherited ordinary execution; they are
not eligible runahead triggers or exploratory instructions in this milestone.
The declared scope keeps exploratory accesses inside the existing cacheable RAM
region, with no MMIO reads, page walks, privileged execution or domain switches
inside the explorer.

On accepted entry, the real backend flushes the trigger and all younger names,
the frontend redirects to the trigger PC, and new architectural dispatch and
retirement stop. A store gate blocks formation of new normal store requests on
the entry edge. Previously accepted ordinary operations and physical transport
obligations retain their existing ownership and drain normally. Entry does not
fabricate a completion for the stalled load.

## Checkpoint capture, exploration and restoration

The controller captures **4,096 actual committed register bits**: all 32 integer
registers followed by all 32 floating-point registers. The image comes from the
backend's committed maps and actual physical register storage. It is not an
expected-value image supplied by a testbench. The explorer captures the integer
half on the same checkpoint handshake and seeds one register per edge for 32
edges. Its trigger destination is poisoned. Only after initialization does the
wrapper acknowledge the checkpoint and allow the controller to enter EXPLORE.

The controller owns NORMAL, ENTRY, EXPLORE, DRAIN and RESTORE transitions. Normal
architectural permissions remain blocked through the actual restore handshake.
Pseudo-retirement is a separate explorer event; it does not advance the normal
ROB, modify architectural registers, update architectural memory or increment
`minstret`. Ordinary execution units may drain canceled old results, but their
absent backend owners cannot retire or overwrite committed state.

The explorer decodes actual memory-returned instructions. Its supported subset
is ADD/ADDI, XOR/XORI, LUI/AUIPC, BEQ/BNE, JAL, integer byte/half/word/doubleword
loads, and temporary byte/half/word/doubleword stores. Unsupported encodings,
fetch faults, invalid fetch addresses and the finite pseudo-instruction budget
stop exploration. The [engine contract](engine-contract.md) specifies precise
operand, poison, temporary-byte and request behavior.

A known independent load may launch a read-only data prefetch and then poison
its destination. Returned prefetch data never writes an explorer register.
Only complete known temporary-store forwarding yields a known load value.
Poisoned arithmetic remains poisoned, a poisoned address produces no request,
and a poisoned branch uses the declared fall-through exploratory path without a
valid branch decision. Any temporary eviction conservatively prevents further
nonfullyforwarded data prefetches for the rest of that epoch. Temporary stores
have no architectural write port.

DRAIN waits for every accepted explorer instruction read and data prefetch to
return. It may complete before the original trigger returns when an instruction
budget, unsupported instruction or cancellation caused the exit. The normal
service still owns and services that trigger response; restoration never turns
it into a fabricated retired load.

At RESTORE, the backend must be empty. The accepted restore writes the saved
integer and floating-point values into the physical registers selected by the
unchanged committed maps, in every replica. It restores their existing committed
owner generations and simultaneously flushes speculative names. No durable
write may overlap this boundary. The frontend redirects to the saved trigger
PC, and ordinary execution retries it. A PC-based one-shot suppression prevents
that retry from immediately entering runahead again; suppression clears when
that PC actually retires without a trap. A later canceled retry retains the
suppression for its replacement instance.

## Memory reservation, transport and coherent warming

The physical adapter instantiates the earlier full-owner credit ledger and
stores every accepted request in an actual queue entry:

| Reserved class | Slot | Producer |
|---|---:|---|
| Original core service | 0 | Ordinary instruction, data or serialized service traffic |
| Explorer instruction fetch | 1 | Real eight-byte instruction reads |
| Explorer data prefetch | 2 onward | One to four parameterized exploration slots; default two |

The controller separately counts all accepted explorer traffic, including the
instruction-fetch reservation. A full data-prefetch budget cannot consume the
core or instruction-fetch reservations. Physical selection gives core and
instruction-fetch traffic round-robin preference ahead of data prefetches.
Reservation and local arbitration do not establish a bound on an external
provider that withholds request acceptance or responses.

Engine ownership is the full 280-bit parent tuple plus a 64-bit request sequence,
for **344 bits**. The sequence includes instruction reads and data prefetches.
The original core adapter uses a separate domain value (`0xffff`), current warm
reset epoch, hart identity, and monotonic serial. Explorer parents use the
admitted fixed domain zero. Complete owners remain in the adapter and controller
until matching completion; queue index alone is not the ownership contract.

A registered physical holder keeps its request stable until acceptance. Once a
local offer is accepted, cancellation cannot retract that stored obligation:
it must still be sent and drained. The adapter supports delayed, backpressured,
and same-edge physical acceptance/response behavior. It restores the original
service request ID before delivering an ordinary response.

The multi-owner cold-domain guard replaces external IDs with monotonically
allocated transport tags and retains the adapter's private slot ID for return.
It rejects stale and duplicate external responses without consuming another
owner's response slot. Warm reset does not reuse external tags. Exhaustion stops
new ownership until an explicit provider epoch-recycle acknowledgement promises
that no old response can recur. This acknowledgement is stronger than a local
empty indication. Counter and token exhaustion are asserted; no silent wrapping
or unbounded ownership-lifetime proof is claimed.

Every admitted prefetch captures the actual data-cache coherence version. An
accepted, nonerror, unkilled data response may offer a fill to the actual banked
data array. The cache accepts only the current version, considering same-edge
snoops and invalidations. Normal refills have bank priority; a conflicting
prefetch fill is dropped without blocking response drainage. An offered normal
nonread request also suppresses the fill. Ordinary stores and coherence events
advance the version so old prefetch data cannot be installed as a fresh line.
The 64-bit version has an explicit no-wrap lifetime contract and exhaustion
assertion. It is not an unbounded rollover scheme. A successful prefetch fill
warms the cache; it is never an architectural load completion or retirement.

## Trigger timing, interruption and reset

An accepted physical trigger return is registered before it reaches the
controller. The controller notification therefore occurs one edge later. Work
accepted on the physical-return edge remains a valid drain obligation. On the
notification edge, effective exploration permission blocks fresh pseudo-events
and requests immediately. The physical-return observation and controller event
are distinct when measuring how early exploration occurred.

A return accepted on the architectural restore edge is still delivered to the
normal service, but its now-retired controller notification is suppressed.
Notifications are also gated by the active epoch. This prevents a delayed
observer event from being misclassified as a new trigger after restoration.

Quiesce, a pending interrupt, runahead disable and architectural warm reset stop
fresh exploration. Accepted engine obligations remain drainable, with canceled
prefetch fills disabled. The controller finishes checkpoint acknowledgement if
entry is in progress, drains accepted requests, and restores the committed
image. Normal interrupt/privilege handling resumes through the inherited core.
The reset guard additionally waits for every ordinary frontend, execution,
translation, cache, service and transport obligation, not just the runahead
controller's count.

The standalone controller, engine and adapter use an explicit registered bridge
from the core's synchronous local reset. They become available one edge after
local reset releases. A warm reset increments the epoch only after complete
drainage and local reset. Cold reset covers the entire external response domain;
it is not permission to reuse tags while old external responses can return.

## Public observations and qualification boundaries

The new event flags describe pre-edge handshakes. Cumulative counters describe
state before those handshakes. The inherited service's public architectural
retirement records remain registered observations; a checker must account for
that timing difference rather than treating them as simultaneous pseudo-events.

`runahead_checkpoint_o`, `runahead_restore_o`, and
`runahead_architectural_o` use the same packed image layout: integer register
`i` at bits `64*i +: 64`, floating-point register `i` at
`2048 + 64*i +: 64`. Capture and restore event flags identify the valid
checkpoint and restoration boundaries. The architectural image is the live
committed physical-register observation, enabling an independent equality check
throughout runahead and after actual restoration.

Adapter admission, send and response events carry complete request owners,
request/response payloads, class and captured coherence version. Their request
IDs are adapter-private slot IDs. The external bus uses separately allocated
guard IDs; an independent transport checker must bind them on the physical
handshake and preserve the complete owner through the return. Pseudo-events
carry their parent and actual instruction-fetch sequence, original instruction,
operands, next PC, result poison and temporary-memory masks.

The integrated campaign must establish actual architectural trace agreement,
checkpoint preservation/restoration, legitimate pre-return traffic, absence of
exploratory writes, poison/temporary-store correctness, reserved capacity,
response lifetime and strict negative-checker behavior. Earlier component proofs
remain valid only for their exact sources, configurations, bounds and premises.
They do not become proofs of this integrated core by instantiation. Remaining
full-stage interaction products, inherited-suite requirements, identity rollover,
privileged domain policy, performance ablations and graduation are tracked by the
original requirements register.
