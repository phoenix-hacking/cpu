# CPU15 architectural runahead integration campaign

This campaign executes actual fetched RISC-V programs on
`cpu15_runahead_core`. Its runahead engine fetches its own instructions through
the production memory adapter and external transport. The engine starts from
the actual committed integer image and marks the unresolved trigger destination
unavailable. Accepted exploratory instructions never enter the architectural
retirement stream.

This is a scoped implementation milestone. It does not close the original
CPU15 requirements, every consumer/timing interaction, privileged domain
transitions, full reset products, or unbounded memory-service obligations.
The inherited disabled-path campaign is separately derived from the unchanged
CPU14 test; it is not replaced by this program.

## Fixed program and mechanism variants

All scenarios use the same program and initial bytes. A same-PC integer load
executes three committed warmups with value 7. A real architectural store changes
the source to 9; a real fence prevents older-store forwarding to the next call.
The fourth call exercises enabled value prediction before its delayed physical
response returns. A separate untrained, unresolved head load starts runahead
when that mechanism is enabled. The four primary variants enable neither
mechanism, value prediction only, runahead only, and both mechanisms.

The body following the runahead trigger contains:

- A chained ADD/XOR/ADDI/address dependency with unavailable-ancestor depths one,
  two, and greater than two.
- A load with a poisoned address and a poisoned branch followed along the
  documented sequential exploration path.
- Two independent loads that produce actual read-only prefetch transactions.
  Their destinations remain unavailable; returned hint bytes do not fabricate a
  completed architectural load.
- A byte store followed by an incompletely forwarded load; a full-width store
  followed by a fully forwarded load; and signed/unsigned byte loads.
- An unknown byte overwriting a previously known byte, followed by a partially
  poisoned load.
- A direct-map temporary-store collision and an old-address load after eviction.
  Lost store history cannot enable an architectural-memory fallback or a fresh
  hint under this engine's conservative policy.
- A known branch and jump, an exploratory temporary store, and an unsupported
  terminal instruction that stops exploration. Normal execution later reaches
  the same real architectural breakpoint.

| Case | Value prediction | Runahead | Additional accepted behavior required |
|---|---:|---:|---|
| 0 | Off | Off | Baseline architectural trace and authorized coherent stores |
| 1 | On | Off | Actual early predicted consumer, failed-value replay, true-value retry |
| 2 | Off | On | Real checkpoint, exploratory execution, budget exit, restoration, delayed trigger |
| 3 | On | On | Both mechanisms execute in the same architectural program |
| 4 | Off | On | Trigger returns during ENTRY before acknowledgement; no pseudo-retirement |
| 5 | Off | On | Budget/unsupported exit, real response drain, restoration before original trigger return |
| 6 | Off | On | Genuine buffered prefetch followed by a real equal-value coherent peer write; obsolete fill rejected |
| 7 | Off | On | Original physical trigger response accepted on the architectural restoration edge |

Both declared core widths, four and six, execute this campaign with seeds 1 and
42. Seeds alter finite physical/provider delays. The test requires architectural
trace agreement with case 0 and checks every record against the independent
RV64 interpreter. It does not infer performance improvement from the number of
prefetches, pseudo instructions, or checked records.

The four primary ablations use the identical 2,000-cycle response-hold policy
measured from acceptance of the actual trigger read, with the same provider
seed. Per-case receipts report actual elapsed cycles, physical read/write
traffic and observed trigger latency. The trigger is not released early merely
because an enabled mechanism made progress. Separate cases 4–7 deliberately
target event coincidences; their times are not performance comparisons. Every
event-directed held trigger and exploration response has an ultimate finite
4,000-cycle deadline from trigger acceptance, so a defective mechanism cannot
turn the provider into an indefinitely unfair stimulus.

## Independent architectural and checkpoint checks

The existing independent RV64 model decodes instructions and maintains its own
registers and byte memory. It checks each real retired record, including program
counter, next program counter, instruction, destination, memory bytes, and
terminal trap. A separate accepted-allocation queue verifies actual ROB-head
identity, recovery cancellation and retirement ownership. New owners after
restoration cannot retire under discarded trigger identities.

Each saved checkpoint is compared word by word with the independent committed
integer and floating-point images. The restore payload must equal the accepted
checkpoint. After the accepted restoration edge, the actual committed backend
image must equal that checkpoint as well; checking a saved output alone would
not establish that the backend was restored. Architectural instruction count
must remain unchanged while the runahead cohort is live. Every accepted
architectural retirement during its entry/recovery barrier is an error.

The provider may serialize writes before retirement, so the store oracle clones
the independent architectural model and decodes its next instruction. Every
actual core write must be that authorized store with exactly matching address,
mask and bytes. The unchanged coherent fabric supplies a second serialization
observation. Exploratory stores have no authorization to reach either boundary.
The explicit peer write in case 6 is independently classified and counted; it
is not an architectural core store.

## Independent exploration model

`cpu15_wave3_ref_pkg.sv` decodes raw instructions independently of the production
decoder. Its register state carries sets of unavailable ancestors and depth,
not the DUT's poison result as an expectation. Temporary storage uses a
byte-address dictionary and independent direct-map eviction bookkeeping.

Each accepted pseudo event must match the next independently decoded instruction,
control flow, known operand values, source availability, destination, poison,
branch decision, address, byte mask, temporary forwarding and eviction. The
same event must name a preceding real instruction-fetch response with the same
complete context and fetch sequence. A zero value with poison remains unknown.

Every admitted exploratory data read is independently previewed from the shadow
instruction, current ancestor graph and temporary-store history before its
pseudo-retirement is accepted. A corresponding pseudo load must have exactly
one actual admitted prefetch. A forbidden load cannot earn coverage simply by
claiming it was suppressed after emitting a request.

## Real memory and full ownership

`cpu15_runahead_memory_model.sv` is a bounded request/response queue around the
unchanged `cpu11_serial_fabric_model`, which instantiates the real coherent
fabric. Each queued request is actually executed by that fabric. The wrapper
buffers genuine returned payloads and can delay selected read responses while
other accepted requests complete. It does not fabricate FU results, read data,
checkpoint acknowledgements or DUT completion events.

The integrated monitor independently tracks full parent/serial ownership and
traffic class across adapter admission, actual physical send and response. The
external guard's remapped ID is captured from the real accepted bus request.
Each delivered local response must be the same physical payload under that
mapped owner. Two actual exploratory data owners must coexist without using
the reserved normal/fetch slots. Held requests must remain stable. Every
accepted exploratory response obligation must terminate before restoration.

Case 6 holds genuine read responses, then performs an actual coherent peer write
before returning them. Data may be equal, but their captured cache version is
obsolete. The independent event order requires fill rejection; equality alone
cannot qualify the old version. Other scenarios require actual successful fills.

Case 7 exposes the already buffered genuine trigger payload combinationally
through the fixture only while the production controller is in RESTORE. The
physical response and restoration must be accepted on the same rising edge.
No trigger notification may then leak into the completed NORMAL cohort. This
targets a concrete registered-notification lifetime hazard. The ordinary trigger
notification reaches the controller one edge after the physical adapter return;
the checker respects that documented pipeline and retains intervening accepted
obligations for drainage.

## Coverage and checker negatives

The native covergroups contain a finite inventory of completed scenarios,
checked dependency/temporary-store behavior, physical ownership/drain events,
cache-fill outcomes, and actual value-prediction behavior. A bin is sampled only
after its independent check succeeds. Qualification requires the exact complete
bin identities, every ordinary bin hit, zero illegal hits, and no ignored bins.

Real compiled RTL mutations must be rejected at the corresponding independent
checker. An unrelated assertion, timeout, compiler error, or printed label is
not a qualifying negative. Native receipts and raw counters are required before
this source plan can be described as executed qualification evidence.
