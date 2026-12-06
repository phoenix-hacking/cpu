# CPU6 implementation contract

This document defines the implemented two-hart platform. The broader
[graduation plan](../verification.md) remains a separate set of obligations.
The ISA baseline is the repository's immutable RISC-V `20250508` pin, recorded
in [source provenance](../../../docs/sources.md).

## Components and boundaries

`cpu06_core` instantiates two `cpu05_core` harts and `cpu06_fabric`. Hart IDs are
0 and 1; both start at the `RESET_PC` parameter, which defaults to `0x80000000`.
The platform inherits CPU5's RV64 execution, privilege, Sv39, PMP, floating-point
and retirement contracts. CPU6's program tests exercise the shared-memory and
privilege integration; they do not replace CPU5's instruction and FP suites.

Each hart has one physically addressed, direct-mapped, **unified** L1 cache.
Instruction fetch, data and page-table reads use the same private array.
Defaults are 16 lines per private L1 and 64 lines in the shared L2, with
16 bytes per line at both levels. Cache line counts must be powers of two
supported by the corresponding module's parameter checks. Replacement has no
hidden victim buffer. L2 is write-back, write-allocate and noninclusive.

`cpu06_fabric` is a reusable module with CPU5 request/response ports for two
harts and a separate DMA request/response port. CPU7 can instantiate it with
its own cores; CPU6 does not import CPU7. The shared L2 implementation belongs
to CPU5 and can also serve that single-hart platform directly.

## Address and channel contract

| Physical range | CPU behavior | DMA behavior |
|---|---|---|
| `0x80000000`–`0xffffffff` | Private MSI L1s and shared L2; ordinary reads/writes and 32/64-bit atomics | Rejected |
| `0x02000000`–`0x02000007` | Local machine software-interrupt registers; MSIP0 in bit 0 and MSIP1 in bit 32 of the containing 64-bit word | Rejected |
| `0x20000000`–`0x20003fff` | Uncached shared-buffer/device path | Ordinary reads/writes accepted |
| Other physical addresses | Uncached ordinary transactions forwarded to the external endpoint | Rejected |

The external endpoint determines which forwarded addresses exist and may return
an access error. All addresses remain full width. The cacheability decode does
not truncate a high physical address into RAM. The platform does not contain an
autonomous DMA controller, PLIC, CLINT timer or SBI firmware. External interrupt
and time inputs are explicit top-level ports; the local MSIP bits are ORed into
each hart's machine software-interrupt input.

Every channel transfers only on `valid && ready`. A requester holds the complete
request until acceptance, and a responder holds the complete response until
consumption. Each hart has at most one accepted, unfinished memory request.
The fabric keeps requester identity and the 16-bit request ID; IDs may wrap
after their previous operation has completed. Downstream L2 transactions have
a separate ID stream. A response with an unexpected downstream ID or atomic
success indication fails an assertion.

`size` is log2(bytes). Requests retain the actual byte address; `wdata` and
`wstrb` occupy their lanes within the containing 64-bit word. Read, LR and AMO
responses return that entire old word. The core extracts/sign-extends the
requested value. This applies to AMO.W at offset 4 as well. SC returns
`sc_success`; its data field is not an architectural result. Misalignment,
unsupported widths and AMO encodings are rejected before a state-changing
cache operation.

## MSI permissions and transaction phases

Stable states are Invalid, Shared and Modified. Shared permits reading; Modified
is the sole writable copy and may contain the only current data. The controller
stores outstanding work separately from these stable letters: own lookup,
victim transfer, peer lookup, peer permission change, installation, downstream
transfer and final response are distinct states in `cpu06_fabric`.

A private cache captures one command and holds its response. A SHARE,
INVALIDATE or INSTALL command changes the entry only when that command's
response is acknowledged. `snoop_pause_i` can delay the acknowledgment during
verification; production wrappers tie it low. Thus an issued invalidation
command is not an invalidation acknowledgment.

For a dirty read intervention, the owner remains Modified while both 64-bit
beats of its line are accepted into L2. Only after both succeed does the
fabric downgrade the old owner to Shared and install a shared copy for the
requester. For a write, every existing peer copy is invalidated and its
acknowledgment consumed before the new Modified version is installed. A read
hit on the hart's own Modified line retains Modified ownership. It must not
silently convert the only dirty copy into a clean Shared copy.

Private evictions transfer dirty data before invalidating the victim. Because
L2 is noninclusive, eviction from L2 does not invalidate an authoritative
private owner. The fabric snoops the peer by physical address before consulting
L2 on a private miss; it cannot assume an L2 miss means neither L1 has the line.

The `cache_o` observation port exposes each private entry's stable permission,
full physical tag and 128 data bits. The independent scoreboard checks both
the single-writer/multiple-reader invariant and the newest-value invariant.
Equal state letters without equal current data are insufficient.

## Serialization, atomics and progress

There is one global coherence transaction at a time. Round-robin selection
among the two harts and the DMA port advances at request acceptance; another
request is not accepted until the current response is consumed. This produces
a sequentially consistent order for this serialized implementation, a stronger
allowed behavior than RVWMO. It does not implement a store buffer or expose
the complete set of weak-memory outcomes allowed by RVWMO.

`event_o.valid` pulses once at the serialization/completion point. It reports
a monotonically increasing serial number, master, accepted request, result,
old/new word and cache-interaction flags. A stalled final response does not
repeat the event. The old/new debug words describe successful cached
operations; failed SC, error and MMIO events must be interpreted through their
request/result fields rather than treating those debug words as an independent
memory specification. An independent model derives expected values from accepted
operations and its own memory; event data is an observation to check, not a
source of expected results.

All nine base AMO operations are implemented at 32- and 64-bit widths. The
read-modify-write occurs under the same exclusive fabric transaction. A
16-byte granule defines reservation invalidation, while successful SC also
requires the exact LR physical address and width. A successful write/AMO/SC
to a reserved granule clears both harts' matching reservations. SC clears its
own reservation on either outcome. Traps, returns, fences and reset can clear
the issuing hart's reservation through the core's explicit clear output.
Quiesce clears the affected hart's reservation. SC eligibility is captured
when the request is routed; no competing transaction can interleave its
ownership acquisition and update.

No unconditional real-time liveness guarantee is claimed. Forward progress
assumes memory eventually responds, response consumers eventually assert
ready, and verification snoop pauses eventually end. Persistent quiesce
requests are serviced before new traffic; a completed request does not
continually reenter the quiesce scan while held. Bounded test watchdogs catch
loss of progress under the test's explicit finite delays.

## Errors, reset and DMA ownership

L2 installs a refill only after both external beats complete successfully.
On dirty writeback failure, its dirty victim snapshot remains authoritative.
A successful first beat may already have updated external memory; retaining
the complete dirty line makes retry possible without losing the second half.
Similarly, a private Modified owner remains authoritative until its complete
transfer to L2 succeeds. An error can cause harmless earlier replacement
work, but must not commit the requested store/atomic or lose the last newest
copy. Physical RAM and architectural memory may legitimately differ while
dirty ownership exists.

Global `rst_ni` is a **joint cold-reset contract**: all harts, L1s, L2 and the
external transaction endpoint reset together. Outstanding transactions are
abandoned in that domain. This reset does not promise to preserve dirty data
across a power/reset event. A delayed pre-reset response must not be delivered
into a new epoch by the external endpoint.

A supported individual-hart reset requires the following sequence:

1. Stop issuing new work from that hart and assert its `quiesce_i` bit.
2. Allow already accepted traffic and every dirty line transfer to complete.
3. Require `quiesce_done_o` with no `quiesce_error_o`; every private line is now
   Invalid and the hart's reservation is cleared. L2 may still own dirty data.
4. Assert that hart's `hart_reset_i` while the shared fabric/L2 remain running.
   Keep `quiesce_i` asserted throughout the reset and do not release it until
   the hart is ready to restart, so a new request cannot enter between the
   quiesce acknowledgment and reset.

The top-level assertion rejects resetting a hart that has run without successful
quiescence. A failed quiesce preserves its dirty owner; deassert and reassert
the quiesce request to retry after resolving the endpoint error. Abrupt private
cache reset and resetting the shared L2 while expecting its dirty data to
survive are outside the contract. The current suite exercises dirty quiesce
and joint in-flight reset; it does not claim a complete per-hart reset/restart
software campaign.

DMA uses the fixed uncached aperture above. Both CPU and DMA access that
aperture through the serial fabric, so a private cache cannot hide its newest
value. DMA requests to cacheable RAM are rejected. No automatic coherent DMA
snooping or arbitrary cached-buffer maintenance service is implied.

## Executed software scenario and open gates

The shared SystemVerilog image builder emits actual RV64 instructions. Both
harts configure PMP, vectors and Sv39, enter supervisor mode, increment a
shared AMO counter, and enter user code. Hart 1 first records the old user
instruction and data mapping. Hart 0 replaces that PTE and instruction,
orders the updates, performs local fences and raises hart 1's MSIP. The remote
machine handler clears MSIP, executes `SFENCE.VMA` and `FENCE.I`, then stores
an acknowledgment. Both harts subsequently execute the new user instruction
and read the new mapping; user ECALLs return through a supervisor handler.

The scoreboard checks every retirement against separate hart architectural
models and independently checks coherence serialization. The signature
requires old values 7/11 and new values 9/99, correct shared atomic count,
M/S/U execution, one IPI, three delegated user ECALLs, and both local/remote
fence milestones. CPU5 conservatively flushes translation state on several
control transitions; this is not evidence for optimized selective-ASID
invalidation or a concurrent page-walk cancellation design.

Open gates include SMP Linux/SBI/HSM boot, reduced-model formal coherence and
liveness proofs, exhaustive protocol transition/cross coverage, a general
RVWMO execution-graph checker, coherent DMA, optimized MESI behavior and
physical implementation. Their absence is explicit in the generated evidence.
