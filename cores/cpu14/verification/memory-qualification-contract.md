# CPU14 bounded memory qualification contract

The original CPU14 V010–V012 requirement text remains authoritative. This
contract names the implemented capacities and the executable finite domains;
only successful source-bound execution receipts establish completed coverage.
The original wave-two modules and the published banked-cache store-order fix
remain preserved.

## Production implementation

`cpu14_qualified_core` connects `cpu14_memory_pipeline_bounded`,
`cpu14_lsq_bounded`, `cpu14_dtlb`, `cpu14_banked_dcache`, and `cpu11_service`.
Its existing public port interface is unchanged. Additional parameters are
`LSQ_SEARCH_PORTS=2`, `DTLB_PORTS=1`, `DATA_BANKS=4`, `DATA_PORTS=1`, and
`TRANSPORT_MAX_TAGS=65536`.

| Capacity | Implementation and boundary |
| --- | --- |
| Candidate search | Exactly `SEARCH_PORTS` selected LSQ slots have older-store byte-age comparison datapaths. The winning lane's forwarding metadata is muxed directly; no extra selected-load search is instantiated. The cyclic window advances on search opportunities, including empty/blocked candidates, and pauses when a registered cache offer or recovery prevents search. |
| AGUs / store data | Independent finite capture lanes, exact dynamic source generations, and oldest-first compact LSQ admission preserve the established wrapper contract. |
| Checked DTLB | Exact virtual byte address, size, and load/store direction key. Successful complete access checks are reusable only in the same privilege, `mstatus`, `satp`, and complete PMP configuration/address context. A cached byte never authorizes a larger access or another byte. Faults are not cached. |
| DTLB ports | One port denies a lookup on a successful fill; two allow lookup and fill together when result capacity permits. One retained lower translation owner and two finite response slots allow hits while a miss remains outstanding. |
| DTLB invalidation | Context changes and explicit invalidation flush entries. An invalidated in-flight owner still receives its exact response, but cannot refill even if the old CSR values are restored before its response. Unrelated counters and interrupt state do not flush checked access entries. |
| Data cache | Physical bank/row arrays implement demand/refill port use. One-port collisions retain the upstream offer; two ports permit the declared write-first behavior. Invalidation versions prevent new readers merging with an old generation. |
| Lower service | One service MMU and one external physical transport remain explicit limits. Additional search/lookup/bank ports do not assert additional page-walk or external-memory bandwidth. |
| Store visibility | The real architectural head authorizes physical writes. Physical completion precedes retirement, so a retirement stall does not revoke an already authorized store. Speculative non-head stores cannot write. Recovery and warm reset preserve authorized obligations. |

Recovery scans, translation arbitration, and oldest fault/result selection are
separately provisioned; `SEARCH_PORTS` limits ordinary memory candidate/dependence
search, not those unrelated scans.

## Executable finite domains

`bounded-memory-sources.json` builds all eight independent one/two
search × one/two DTLB × one/two data-port configurations, each at two seeds.
The SystemVerilog fixture uses the actual operand-delivery fabric, bounded
memory pipeline, checked DTLB, banked cache, Sv39/PMP service, and coherent MSI
fabric. Independent recipe and byte-address ledgers check dynamic owners,
producer generations, newest-older byte providers, retained addresses and
permissions, exact accepted transactions, and final physical bytes.

Each configuration/seed declares 612 cells:

* 504 split-store cells: two address homes × two data homes × two consumer
  clusters × address-first/data-first/both-ready × seven overlap/population
  forms × three coherent outcomes. Overlaps cover full width, low/high byte,
  middle halfword, high word, disjoint word, and an overlapping younger store
  supplying the newest bytes to two loads. Coherent outcomes are no probe,
  an actual peer write to the neighboring word in the same line, and an actual
  peer write to the loaded word. Legal data-first 64-bit cases also use FP store
  data. No illegal byte FP store is substituted for an FP access.
* 68 resource cells: nine independently witnessed limits × pure loads/mixed
  stores × warm/cold Sv39 pages × short/long retained retry. The nine limits
  are AGUs, compact LSQ slots, translation FIFO, shared MMU service, MSHRs,
  cache response ownership, finite candidate search, DTLB lookup/fill ports,
  and data-bank demand/refill ports. Four cold-page response-hit points are
  excluded because a warm-hit response-slot experiment cannot truthfully be
  a cold-page lookup. Actual cold-page response behavior is exercised by the
  other eight resources and the nonblocking miss/merge domains.
* 12 permission cells: a byte-authorized access followed by a denied larger
  PMP access, denied PMP store direction, and a read-only Sv39 leaf rejecting
  a store, each with warm/cold pages and short/long retained response. Expected
  causes are respectively 5, 7, and 15. Every fault owner and healthy companion
  drains without an unauthorized physical write or a false replay.
* Eight memory recovery cells: surviving older load, completed/uncompleted
  oldest merged load, and no/real peer probe. Real resolving store translation
  and load return coincide; older obligations and store bytes survive.
* Twenty memory reset/drain cells: five actually occupied pipeline boundaries
  × read/head-authorized store × no/accepted peer obligation. Old external tags
  cannot satisfy a reused local owner after warm reset.

`recovery-composition-sources.json` separately connects the actual qualified
instruction backend to the bounded LSQ/DTLB/banked cache/service/coherent fabric.
An independent functional-unit boundary responder supplies accepted scalar and
branch results; memory results and replays always come from the real pipeline.
Its 256 cells per seed cross four placement modes/policies, one/two register and
link ports, two remote latencies, both branch/replay age orders, both completed
load states, low/high queue pressure, and no/real peer probe. On the required
edge a third request actually merges into an outstanding miss, an older store
translation resolves a violation, an older load return is accepted, a staged
branch miss competes by age, and a completed architectural head has commit ready.
A probe changing the miss generation instead requires a new allocation, never
an attachment to stale data. The independent edge oracle checks exact cutoff,
inclusivity, restart PC, branch durability, same-edge commit suppression,
survivor maps, physical-register reclamation, exactly three core physical
transactions, five upper translations, and the one surviving store's final bytes.

The standalone checked-DTLB domain has four entry/port configurations, two seeds,
and exact value/owner checker negatives. It directly checks exact address,
size, direction, all protection-context components, restored-context stale
fills, invalidation, faults, hit-under-walk, simultaneous lookup/fill and retained
response owners.

The standalone search-isolation domain uses one/two comparison lanes, two seeds,
and an exact fairness-checker negative. Twelve cells per run cross ordinary
loads, continuous hot-slot owner replacement, and an older store waiting for
data with independent younger loads, under two periodic request schedules and
two response delays. Each pending translated owner must be visited within
`ceil(ENTRIES/SEARCH_PORTS)` actual search opportunities. Physical request,
full-forwarding, completion and replacement-owner ledgers reconcile exactly.

## Evidence and reproducibility

Each campaign reuses `tools/cpu14-wave3.py` solely as a source-hashing native
build/run executor and receipt/archive writer. Architectural, byte, permission,
ownership and age checks live in SystemVerilog. The campaign wrappers require
complete, duplicate-free cell inventories and exact negative fatal IDs.
Positive coverage cannot be supplied by a negative run. Debug-focused runs
terminate with a separate `DEBUG_ONLY` marker and cannot satisfy a positive
campaign receipt.

Native compilation uses the pinned Verilator and fatal warnings. Whole-core
lint has no warning exemptions. Standalone leaf lint suppresses only unused
package constants, with all signal, width, latch, driver and functional warnings
remaining fatal. The full canonical gate must validate the checked-in source
hashes, actual execution archive, complete run inventory and exact observed
outcomes without requiring historical native binaries.
