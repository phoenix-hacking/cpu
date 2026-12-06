# CPU11 implementation and observation contract

CPU11 is an integrated RV64IMAFDC processor, with the inherited machine/supervisor/user privilege, Sv39, PMP, CSR, interrupt, coherent SMP and device contracts. Its default backend accepts and retires an ordered prefix of two instructions. The same backend supports `WIDTH=4` for CPU12. Every queued instruction receives a monotonically increasing, nonzero 64-bit token. Token wrap is unsupported and asserted; circular queue index reuse does not reuse a token.

## State and ownership

`cpu11_backend` owns the ROB and integer/FP physical registers. `cpu11_lsq` maintains one memory record for each corresponding live ROB slot. The `live_t` boundary provides the exact owner token, decoded operation, head status, source tokens, independently ready operands and completion state. The LSQ can collect a store address before its data, or its data before its address. Records disappear when their ROB owner disappears; old responses remain distinguishable after the slot is reused.

All ordinary integer and FP loads/stores go through the LSQ. Arithmetic uses the two ALU ports, MDU and FP port. The remaining serial port handles atomics, fences, CSR/context operations and other irreversible service. The backend's result arbiter admits at most one of those five unit responses or the LSQ response per cycle. A memory launch and its response have separate handshakes.

Memory scheduling policies are runtime choices, with identical physical disambiguation and recovery:

| Policy | Unknown older store address | Known overlapping store |
|---|---|---|
| Conservative | Wait for resolution | Wait for the youngest required byte producer's data, then forward/merge |
| Blind | Execute eligible cacheable loads | The same exact byte rules |
| Store Set | Wait when the tagged PC relationship names that exact live older store token | The same exact byte rules |

A load's captured LFST dependency is a complete dynamic token. The LSQ checks that this token still belongs to a live store. A recycled queue slot cannot satisfy it. Tagged SSIT entries merge on a true physical violation and age after a configurable number of allocations. Aging and PC collisions may change stalls; they cannot disable the exact search.

## Byte selection and trace values

For each aligned-word byte, choose the greatest token among physical stores older than the load that cover that byte. The candidate must have both a successful translation and ready data. Stores younger than the load never participate. If a youngest candidate lacks data, the load waits; an older ready store cannot replace it. Different virtual pages that map to the same physical bytes participate in the same comparison. Matching page offsets in different physical frames do not.

The architectural load uses only its requested byte mask, with the specified signed/unsigned extension or FP boxing. For compatibility with the inherited retirement checker, CPU11 also produces deterministic **full aligned 64-bit `mem_rdata`**: cache data plus eligible older-store bytes. Thus the implemented baseline conservatively tracks all eight byte producers, including bytes outside a narrow load's architectural mask. This can add waits and replays; it never permits an unrequested byte to alter the architectural result. `forward_mask` and `byte_source` describe all eight trace bytes, while `mask` describes the requested architectural bytes.

A fully forwarded eight-byte word needs no cache read. Partial word coverage reads the clean cache and overlays the remembered producer bytes. A faulting translation cannot forward, install a valid load result or authorize a store.

## Recovery ordering

The exact violation search sees a newly translated older store and every younger load that executed or already holds a physical request. For an overlapping byte, a store token newer than the load's recorded producer means the load's observation needs repair. The oldest contaminated load supplies the recovery cutoff. The backend removes that load **and every younger instruction**, rebuilds speculative rename/free state from survivors, and redirects to the load's PC. Already returned consumers and late unit responses receive the same treatment; no selective replay is claimed.

A snoop conservatively replays the oldest outstanding executed reader of the affected 16-byte coherence line. This prevents an externally visible same-line load order from escaping the serial coherence observation model.

On a cycle with a live memory replay, retirement is suppressed before state changes. An accepted older branch recovery may select an older, noninclusive cutoff. A younger branch cannot override an older memory cutoff. A previously completed head exception waits through a coincident replay edge and then retires precisely, alone, with its corrected CSR trap target. The independent backend bench checks both branch/replay age orders and a head-fault race.

Held translation, data and physical requests are transport obligations. Squash removes consumers; it does not withdraw an offered ready/valid request. Late results are rejected by token ownership. The held output buffer may still present a killed result until the backend consumes/discards it.

## Clean nonblocking cache and coherent authority

`cpu11_dcache` is a clean 64-bit-word cache above the inherited CPU6 MSI caches and their dirty eviction/writeback machinery. Default resources are eight words and four MSHRs; the adversarial unit uses two words and two MSHRs. It accepts hits during a miss, queues independent misses, and merges same-word consumers. The lower provider permits **one physical transaction at a time**. Multiple queued MSHRs and live consumers do not imply simultaneous lower-memory transfers.

Each miss has a private transport token, a coherence version and a set of exact consumer tokens. Snoop/context invalidation and accepted writes advance the version. A new request may merge only with a same-address miss of the **current version**. An old invalidated transport drains but cannot acquire new waiters or install a current cache line. This condition is required even when all its original consumers were killed. Returned data fans out once to each surviving waiter; errors do not install a line.

Stores and uncached/device reads use the irrevocable bypass. A store is authorized only at the ROB head. It invalidates corresponding clean copies, writes through the authoritative fabric, and completes before retirement. There is no speculative store drain and no additional post-retirement store buffer in this baseline. The inherited dirty MSI cache retains responsibility for dirty eviction, ownership transfer and writeback. Remote serialized successful writes, AMOs and successful SCs (including DMA) invalidate the clean replica and trigger LSQ reader recovery. Failed SCs do not publish a write.

A bypass transaction reserves response capacity while offered or outstanding. Demand MSHR requests and returned data cannot overwrite that response. Dead consumers release local records, while a held or accepted physical request retains its transport ownership until completion. The fairness/progress assumption is eventual acceptance and response from the lower memory system.

## Privilege, serial service and reset

`cpu11_service` arbitrates demand fetch, translation and cache traffic and executes head-only serial operations. Every architectural access receives translation and PMP checks. Its CSR copy widens the retirement count to three bits so CPU12 can increment `minstret` by four correctly. Trap/context changes invalidate frontend translation hints and the clean cache; previously captured fetch hints are qualified by the service context generation.

Prefetch requests, used by CPU12, are nonbinding. They cannot walk a new virtual page, touch MMIO, create a trap, or install an executable hint across a context change. Their translation shortcut is restricted to the page of a successful demand fetch in the current context, followed by execute/PMP and RAM checks.

Cold reset jointly resets core, transport owner and memory model. A supported per-hart warm reset first quiesces the coherent endpoint, as in CPU6. Arbitrary asynchronous reset of a live irrevocable store without an external drain protocol is outside the interface contract. Assertions and reset tests distinguish killed speculative work from obligations that the provider still owns.

## Public observations

See [interface.md](interface.md) for typed ports and the frontend service boundary.

| Observation | Meaning |
|---|---|
| `memory_issue_o`, `memory_token_o` | Actual LSQ launch, including faults that have no ordinary memory event |
| `memory_event_o`, kind 0 | Load executes; records PA, requested mask, all eight producer tokens and whether unknown stores were bypassed |
| `memory_event_o`, kind 1 | Store is authorized at the head; `value` is lane-aligned write data |
| `memory_completion_o`, kind 2 | A completed LSQ entry is copied into the held result buffer; this is earlier than possible backend acceptance |
| `memory_replay_o`, kind 3 | Oldest inclusive recovery token; `related_token` names a resolving older store, or zero for a snoop |
| `memory_translation_o`, kind 4 | Translation response with token, PA, fault, cause and tval |
| `memory_result_o.valid && memory_result_ready_o` | Backend accepts the held memory response |
| `retire_o[]`, `retire_token_o[]` | Service-registered, corrected architectural retirement and exact dynamic identities |
| `recover_valid_o`, token/inclusive/PC | Current branch, replay, or full context recovery; full context recovery uses token zero |

These are observations for independent scoreboards. They do not replace a separate architectural reference, global coherent-memory model or independent byte-age model.

## Proof and scope limits

The executed simulation campaign, its defined functional bins, and the source-bound requirement matrix are separate deliverables. Assertions check lifetime, conservation and ready/valid stability in all executed runs. No unbounded proof of the complete LSQ/cache/coherence product machine, universal RVWMO certification, arbitrary physical timing guarantee, Linux userspace qualification, or physical implementation result is claimed. Optional Bloom filters, banking, selective replay, multi-slot/context-sensitive Store Sets, multiple lower transports and an additional dirty nonblocking L1 are not enabled; exact search remains the required baseline.
