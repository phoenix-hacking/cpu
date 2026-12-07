# CPU11 executable verification map

The canonical source lists, commands, seeds, counter gates and exact negative
identifiers are in [sources.json](sources.json). Every suite runs against this
stage's actual core or named unit. Shared components are explicit dependencies;
passing an earlier core is never substituted for running CPU11.

| Tier | Independent checks | Mandatory exercised work |
|---|---|---|
| `fast` | SV ISA interpreter, independently authorized visible stores, transport identity, cross-policy final architectural state | 75 programs per timing campaign; 50 comparisons of all integer/FP registers, non-timing CSR state and architectural bytes across the three memory policies |
| `inherited` | Complete inherited RV64IMAFDC instruction, exception and CSR corpus on CPU11 | 23 directed program variants under four seed/delay configurations; pinned independent FP vectors |
| `smp` | Two per-hart token/version/byte ledgers, independent ISA interpreters, global coherent memory and ownership model | Real M/S/U two-hart software, atomics, IPI, remapped data/code, acknowledged remote fences; all three memory policies and two timing configurations |
| `frontend` | Independently driven registered-retirement boundary on the real basic frontend | IRQ drain ending with newly visible prefixes of one and two retirements, plus older committed-PC fallback; exact injected PC and one-shot ownership |
| `unit` | Independent circular ROB/PRF lifetime and architectural state model | Integer/FP exhaustion, held requests, stale completion after reuse, nested recovery, all legal dispatch prefixes, inclusive load replay and event-priority cases |
| `lsq` | Exact independent byte-address and producer-age model | Conservative/blind/Store-Set modes, 435 aligned width/offset combinations, 28 store-width/load-type cells, overlap classes, split readiness, aliases, permission failures, predictor lifetime/aging/collision, snoops and late transport |
| `cache` | Independent backing bytes captured at lower request acceptance, dynamic waiter ledger | MSHR merge, hit under miss, killed subsets, generations, local-write/invalidation races, output stalls, capacity, failed fills and reset |
| `uvm` | Accellera UVM constrained transactions, passive bus/retirement/execution/memory monitors, independent SV architectural and byte-age scoreboards | All inherited profiles, memory scenarios under all policies, random request/response/commit stalls, reset, measured covergroups and exact checker negatives |

## Architectural memory profiles

The actual instruction bytes live in
[the CPU11 program package](../tb/cpu11_program_pkg.sv). Profiles 0–14 inherit
the prior scalar/privileged/FP and scheduling tests. New profiles 15–24 exercise
unrelated loads behind unknown stores, violating loads with dependent chains,
mixed-byte forwarding, separate address/data readiness, learned dependence,
fences/atomics/device accesses, MSHR pressure, branch recovery, precise faults
and distinct virtual addresses mapping the same physical bytes. Profiles 25–29
also run on CPU11 as architectural baselines for CPU12's wider implementation.

The fast suite emits `CPU11_EXPERIMENT` records with cycles, retired
instructions, load forwarding, replay, learned waits, misses, merged consumers
and peak MSHRs. Timing counters are measurements; exact architectural
comparisons exclude only the cycle counter. Prediction changes cannot excuse a
wrong register, byte, exception or instruction count.

## Memory and coherence oracle

The single-hart memory oracle separates the committed ISA byte image from
externally authorized effects. A store must belong to the independently decoded
oldest instruction before it can become externally visible. A speculative read
cannot overwrite the reference value for an atomic operation. Every load,
translation, execution result and replay is identified by its dynamic token.

The multicore adapter replaces the older one-pending-operation assumption with
per-token ownership. Each load captures an independently computed coherent
word plus exact older-store byte contributions. Remote writes invalidate live
load observations; a discovered dependence must replay before retirement.
Atomic values and SC outcomes come from the independent global serialization
and reservation model. The global model also checks every fabric value and
MSI permission pair. The architectural interpreter never uses the DUT's load
result as its expected value.

## Negative experiments

The normal checker must reject each declared corruption at its exact fatal
identifier: architectural value, dependent source value, forwarding byte age,
replay cutoff, LSQ byte overlap, stale learned-producer release, premature PRF
reuse and leaked recovery ownership. A timeout, unrelated assertion, missing
counter or simulator crash does not count as a successful negative. Negative
runs do not contribute positive coverage.

## Reproduce and assess

```sh
make regress CPU=11 JOBS=2
make coverage CPU=11
make report CPU=11
make coverage-audit
make graduation CPU=11
```

The final command is intentionally strict. See
[requirements.json](requirements.json) for every original mandatory scenario
and additional graduation obligation. A passing executable campaign does not
close unmeasured interactions, reduced formal proofs, Linux qualification or
physical implementation. See the [implementation contract](contract.md) for
cache ownership, blocking lower transport, speculative effects and reset scope.

## Complete finite interaction products

The original 137 canonical runs and their acceptance thresholds remain in the
manifest. Eight additional tiers add 23 runs: two positive executions per tier,
and seven exact same-binary negatives. The resulting inventory is 160 runs.
The complete finite input domains are in
[matrix-domains.json](matrix-domains.json); their deterministic enumeration is
[generate-matrix-domains.py](generate-matrix-domains.py). The generator describes
experiments and exclusions. It does not read logs or certify execution.

Each positive matrix run must individually report every legal cell in every
group assigned to that run. Coverage cannot be assembled by unioning seeds.
A `CPU11_MATRIX` witness is emitted only after the cell has exercised the actual
DUT and completed its independent checks. `tools/stage-qualification.py`
recomputes each Cartesian domain, checks the explicit legal exclusions, rejects
missing/extra/duplicate witnesses, and requires matching normal build/run
provenance before producing a certificate. A pass marker by itself cannot close
a requirement.

| Requirement | Mandatory products | Legal cells per positive execution |
|---|---|---:|
| V001 | Three policies × unresolved older-store count × actual cache hit/miss × true physical alias or either independent address class | 36 |
| V002 | Actual LSQ detection delay × dependent depth × offered/outstanding/completed reader × retirement readiness | 72 |
| V003 | Every legal width/offset/overlap geometry × producer age × available/unavailable store data | 2,610 |
| V004 | Address-first/data-first/same-cycle × true/false alias × source latency × policy | 54 |
| V005 | Physical/virtual alias × translation timing × access outcome; actual MMU/PMP page condition × demand/prefetch × bare/Sv39 × eventual demand/discard | 84 |
| V006 | SSIT absent/hit/collision/aged × exact LFST occupancy × true/false relationship, with the consequent wait and violation outcomes | 16 |
| V007 | Squash/head completion × slot traversal/reuse × predictor training generation × waiter count | 24 |
| V008 | Merged waiter count × every killed subset × held/accepted/returning refill × actual MSHR pressure | 84 |
| V009 | Eviction/refill/store/peer-probe combinations × I/S/M state × actual channel blockage × measured first-grant arbitration | 108 |
| V010 | Both measured reader issue orders × equal/distinct observed values × probe position × fence variant | 36 |
| V011 | LSQ serial/head boundary product, plus actual FENCE/AMO/LR-SC/MMIO/store × queue occupancy × speculation × real peer invalidation | 132 |
| V012 | Recovery cause combinations × branch/reader age × returning/completed reader × retirement readiness | 40 |
| V014 | Store obligation × MSHR/replay occupancy × cold reset/full flush × late response; actual warm hart reset after dirty quiescence; actual fence/SATP/walker-response context races | 124 |
| **Total** | **17 groups across the 13 applicable original verification requirements** | **3,420** |

V013 remains the explicitly optional filter/banking requirement; these tests do
not claim an implementation of that optional optimization.

### Source and oracle boundaries

`memory-matrix` connects the real LSQ to the real nonblocking data cache. Its
independent byte-address model selects the youngest older store for each byte,
records translation outcomes, and computes the exact oldest replay cutoff.
V001's aliasing stores cover only part of the word, so even conservative
forwarding must perform the advertised actual cache hit or miss. V003 enumerates
all 435 naturally aligned store/load encodings and offsets. A geometry such as
`s1l2a2b0` means a two-byte store at offset 2 and a signed four-byte load at offset
0; those fields uniquely determine its exact overlap mask. The geometry domain
preserves every legal width pair and overlap, including disjoint bytes. It is
not a count of three coarse overlap categories.

`backend-matrix` connects the actual LSQ and backend. Delayed physical
translations produce real late-store replay events; independent execution
responses use distinguishable opaque arithmetic and a separate dynamic register
version model. Each cell checks that the older store survives, every contaminated
pending or completed descendant is removed, stale results cannot update the
architectural state, and corrected reexecution consumes the store's bytes. The
same backend driver also provides CPU12's four-lane prefix product under its own
CPU12 source lists, parameters, runs, and certificates.

`coherence-matrix` instantiates the actual inherited MSI fabric, both private
L1s, and L2. Its separate serialization/byte/reservation ledger checks every
coherent event and every valid private line. Both arbitration outcomes are
primed through a completed real transaction and checked at acceptance. Blocked
channel cells must observe a held private response, dirty external writeback,
external response, or core response before release. A pure warm store/read hit
cannot create an external refill or writeback; the 12 corresponding impossible
cells have explicit causal exclusions.

`serial-matrix` connects the real backend, LSQ, privilege service, and two-hart
coherent fabric. It creates two, four, or eight actual occupied backend entries.
All remaining slots contain actual independent ordinary loads, so the full
backend window also fills every LSQ slot available beside the serial operation
and optional older producer. An older pending operation must prevent a younger
irreversible operation from issuing; independent cacheable reads may progress. The peer performs a real same-granule store that invalidates a primed
private line. An independent reservation ledger checks the resulting SC
success/failure, while independent authoritative bytes and register versions
check AMO old/new values, ordinary stores, and device effects. Head accesses may
also be held by an external ready signal to test their stable service ownership.

`reset-matrix` distinguishes an unissued speculative store, an authorized
cache-owned offer, a physically accepted store awaiting response, and a
completed store. Full flush removes speculative owners while draining already
authorized transport obligations exactly once. Joint cold reset cancels the
DUT and provider together; this contract never injects a pre-reset response
into a newly reset transport namespace. Already written backing bytes remain
and are checked by a fresh dynamic load. `warm-reset-matrix` separately uses
the actual CPU11 SMP wrapper: real software leaves resident dirty data,
quiescence transfers ownership before reset, and the restarted hart plus a
cold-held peer both check the retained data through independent ISA models.

`service-matrix` drives the actual service and MMU through public ports. CSR,
FENCE.I, SFENCE.VMA, and SATP changes execute and retire through the serial
channel. A separate three-level page-table/address model distinguishes old and
new physical code pages. The simultaneous response case requires the old
walker response to remain unaccepted on the invalidating retirement edge,
then requires a fresh walk and correct new-context bytes. The narrow permission
case respects four-byte PMP TOR boundaries: fetch at `VA+2` is authorized for
one halfword, and the subsequent halfword at `VA+4` faults precisely.

### Added checker sensitivity controls

Each negative uses the exact executable, source list, parameters, and positive
campaign as its paired control. Observation mutations do not alter the DUT or
the independent expected architectural state. The warm-reset protocol negative
instead violates the actual wrapper contract and must reach its RTL assertion.

| Negative run | Paired positive | Required fatal identifier |
|---|---|---|
| `memory-matrix-overlap-negative` | `memory-matrix-seed-1` | `CPU11_LSQ_OVERLAP` |
| `cache-matrix-waiter-negative` | `cache-matrix-seed-1` | `CPU11_CACHE_MATRIX_WAITER` |
| `backend-matrix-recovery-negative` | `backend-matrix-seed-1` | `CPU11_BACKEND_RECOVERY_LEAK` |
| `coherence-matrix-dirty-negative` | `coherence-matrix-seed-1` | `CPU11_COHERENCE_MATRIX_VALUE` |
| `reset-matrix-obligation-negative` | `reset-matrix-seed-1` | `CPU11_RESET_COMMITTED_OBLIGATION` |
| `serial-matrix-head-negative` | `serial-matrix-seed-1` | `CPU11_SERIAL_HEAD_AUTHORIZATION` |
| `warm-reset-matrix-protocol-negative` | `warm-reset-matrix-seed-1` | `CPU11_RESET_REQUIRES_QUIESCE` |

The shared UVM monitor also samples actual cache and lower-transport
valid/ready acceptance, not merely offered payloads. Separate dictionaries
track accepted dynamic consumers and physical transport tokens. A lower
response must have an accepted owner; repeated acceptance and changed accepted
payloads are fatal. Held cache and lower requests have interface assertions,
and the ordinary UVM report exposes `cache_accepts`, `lower_accepts`, and
`lower_returns` alongside the existing offer and architectural counters.
