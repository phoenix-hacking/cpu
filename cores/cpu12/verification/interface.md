# CPU12 frontend contract

## Integrated boundary

`cpu12_core` is a four-wide core; its execution and memory subsystem are the
parameterized CPU11 backend, LSQ, nonblocking data cache and privileged service.
The core preserves RV64IMAFDC, M/S/U, Sv39, PMP, precise traps, atomics and the
CPU6 coherent two-hart platform. `cpu12_smp` supplies two instances and requires
fabric quiescence before a hart reset, exactly as the inherited platform does.
CPU11 does not depend on any CPU12 source.

The external instruction/data fabric remains **64 bits per transaction**. Four
real decoder lanes consume a buffered, authorized 32-byte instruction window.
Four-wide delivery therefore requires enough previously fetched bytes; it is
not a claim that this fabric supplies four arbitrary 32-bit instructions each
cycle indefinitely. The backend has four rename/allocation and retirement lanes
but retains the two integer, one multiply/divide, one floating-point, and one
serial-service execution-port mix.

`gshare_i` is retained for source-compatible testbench controls. CPU12 uses the
new tagged geometric-history predictor; that legacy selector has no effect.
`prediction_enable_i=0` uses sequential regions and decode discovery, retaining
architectural recovery. `PREFETCH_ENABLE=0` disables optional prefetch requests.

## Request ownership

The service boundary is CPU11's `fetch_req_t` / `fetch_rsp_t` valid/ready channel.
Every accepted request carries a nonzero 64-bit request token and a 64-bit epoch.
Its response returns the exact token, epoch and requested address. A held request
remains stable until accepted, even if a redirect makes it obsolete. Accepted
obsolete requests drain; their responses cannot install executable bytes.

The word is aligned to an eight-byte boundary. Response `size=3` authorizes all
four halfwords; response `size=1` authorizes only the requested halfword. The
aligner cannot consume other bytes just because they occur in the same response.
A missing second halfword of a 32-bit instruction requests that halfword using
the original instruction PC, and faults retain that PC and the missing address.

There are four outstanding frontend slots by default. Prefetch may occupy at
most three; demand has priority and the remaining slot. Coalescing compares the
current epoch and aligned word address. A prefetch joins an existing word instead
of creating a duplicate transaction. A demand waiting for a prefetch retains its
architectural permission/fault obligation: a dropped prefetch does not satisfy
that demand.

The initial policy only generates prefetch candidates in the page of a successful
demand translation. The service still checks execute permissions and rejects
side-effecting device accesses. A rejected or faulting prefetch is nonbinding;
its drop cannot become an instruction exception. The cross-page prefetch walker
is an explicit later experiment, not an implemented feature. Demand crossings,
including compressed boundaries, are supported. Invalidation removes the known
page, byte-cache authorization, prediction state and old response eligibility.

## Four FTQ lifetimes

Each 16-byte predicted region has a monotonic nonzero 64-bit identity. Physical
slots wrap independently of that identity. Prediction allocates a region;
prefetch scans its two word candidates; demand advances its byte cursor; queued
and dispatched instructions keep immutable lookup metadata until retirement.
An instruction decoded across a region boundary belongs to the region containing
its first halfword.

A region is reusable only after delivery is complete or cancelled, its decoded
queue references are zero, and its backend-owned references are zero. A raw
backend commitment marks ownership protected before the privileged service's
registered architectural retirement releases it. This separation is necessary
when an older commitment and a younger full recovery occur on the same edge.
The same service register boundary matters for interrupts: an empty backend may
coincide with the final visible retirement prefix. IRQ injection uses that
prefix's youngest next PC, bypassing the older committed-PC register.

A branch redirect retains the exact cutoff token and removes strictly younger
uncommitted owners. Memory-order replay includes the cutoff. A full recovery
uses cutoff zero. Already committed owners survive until their registered retire
observation. Decode-time corrections and backing overrides cancel only younger
regions that have not delivered instructions. One FREE event per cycle preserves
complete public visibility even if many empty regions are cancelled together.

## Predictor

The fast layer has a 32-entry, fully tagged, direct-mapped BTB, eight halfword
control positions per 16-byte region, and a 64-entry two-bit direction table.
The backing predictor has a separate 64-entry two-bit base and three 64-entry,
10-bit-tagged tables at history lengths 4, 16 and 48. Each tagged entry has a
signed three-bit direction counter and two-bit usefulness. The longest matching
table supplies the provider; a weak, unused provider selects its alternate.
Misprediction allocates a longer history at zero usefulness, or ages eligible
entries if no allocation is possible. Every 64 committed controls halves all
usefulness counters.

Indices/tags are XOR folds of saved raw history. This implementation recomputes
the folds combinationally from an immutable 64-bit snapshot; it does not claim a
physical timing implementation of incremental folded-history registers. Training
uses the original saved index/tag/provider/alternate context and qualifies any
current provider tag before updating it. Training happens at architectural
retirement, excluding wrong-path controls.

A 64-entry tagged indirect-target table distinguishes full PC and 16 history
bits. An eight-entry RAS implements x1/x5 push, pop and coroutine pop-plus-push.
Overflow discards the oldest return address. Empty pop leaves the stack empty and
falls back to the target predictor. Checkpoints retain the complete stack data,
not only its pointer. The first predicted taken control ends a block; later
control slots neither redirect nor contribute history/RAS changes.

Backing predictions retain their original FTQ identity and allocation epoch.
An override requires that region to remain live, uncancelled, at its initial
cursor, and free of decoded/backend references. A late or obsolete result is
observed as stale. Decode discovers absent controls and stale BTB positions,
including a predicted halfword inside a real 32-bit instruction, and redirects
at an actual instruction boundary.

## Lookahead and reset

Lookahead degree is bounded from zero through four regions and reconsidered
every 32 cycles. MSHR/inflight pressure or zero path confidence decreases degree;
low pressure with at least two active regions and sufficient confidence increases
it. A recognized backing agreement increases confidence; overrides and decode
corrections decrease it. BTB absence never establishes confidence. Useful/late
prefetch counters are observations; they are not mislabeled as the confidence
input of this initial controller.

Cold reset is a joint core/service/transport reset: accepted old transactions are
cancelled by the service. Independent warm reset while an external responder may
reuse old token/epoch values is not supported. The SMP wrapper instead enforces
quiescence for a running hart reset. The unit suite resets active internal
consumers and the transport together, and separately returns obsolete responses
after ordinary recovery/fence epochs.

## Counter units

Counters intentionally retain their observation units. `prefetch_requests` counts
accepted transport transactions. `prefetch_useful` counts decoded instruction
starts that consume a prefetched authorized halfword. `prefetch_late` and
`coalesced` count suppressed candidate opportunities while a matching outstanding
word exists, so repeated wait cycles can contribute more than once. These units
must not be divided into a percentage of useful requests without a separate
per-request ledger. The UVM/standalone transport monitor provides that ledger;
the raw counters are useful for comparing identical workloads and timing.
