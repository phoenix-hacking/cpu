# CPU14 finite stage qualification contract

CPU14 is the six-wide scalable-backend stage of the RISC-V curriculum. Its gate
retains every original CPU14-V001–V014 scenario and CPU14-G001, the original
interaction wording, and the normative verification plan below `## Environment`.
Passing this contract means the declared implementation and finite execution
domains have complete source-bound evidence. It is not an unbounded proof of an
arbitrary CPU configuration or a claim of industrial sign-off.

## Implementation and interfaces

The qualified core uses six atomic rename/retirement lanes, a 16-entry backend,
48 integer and 48 FP physical registers, eight LSQ entries, four PRF banks per
home/namespace, two read replicas, two ALUs plus MDU/FP/serial ports, and two
retained durable-completion outputs. Backend interaction fixtures also exercise
40-register namespaces. Four-lane and one-bank configurations retain strict lint
and historical regression coverage. Six-wide retirement does not imply six-wide
decode, six ALUs, or sustained six IPC.

Four runtime profiles cover central reference, banked delivery, clustered queue
balance, and clustered first-source locality. Their one/two-port quotas and
positive local/remote latencies are explicit in each source/run manifest. Actual
architectural traces must match the independent inherited interpreter. Performance
counters must agree with separately observed accepted events; equal timing is not
an architectural requirement.

An accepted deterministic ALU request may reserve a future capture edge. That
promise contains no operand value. Only the matching actual nonfaulting result can
launch data; missing, faulting, killed or replaced ownership cancels the promise.
Variable-latency units and loads cannot unconditionally promise a cache hit.
Busy clearing, replicated PRF writes and ROB completion require accepted durable
writeback, even if a consumer captures validated ALU data earlier.

The bounded memory path has independent AGU, store-data, LSQ-search, DTLB response,
cache-bank and MSHR constraints. The DTLB caches an exact checked access and its
full translation/protection context, including access extent and direction. It
does not invent a broader page permission from one checked byte range. The
downstream MMU and physical transport remain single-request services. A port
increase is not a claim of more external DRAM transactions per cycle.

Ordinary stores retain separate address/data generations and exact byte-age
forwarding. An irreversible store requires its live ROB owner to be head; it may
precede final retirement and is not delayed solely by the retirement-ready input.
Held killed requests drain their original transport identities. Bank arbitration
preserves an accepted unsent store ahead of a younger lower-memory read.

Quiesce blocks normal and IRQ dispatch, then drains all accepted obligations.
Warm reset requires a qualified local idle interval and external coherent-idle
barrier. The cold-domain guard retains external transaction tags across local
reset, rejects old/duplicate responses, and fails closed on tag exhaustion. A
provider recycling acknowledgment promises that no old-epoch response can ever
recur. Cold reset requires the external providers to join the same reset domain.

## Required finite campaigns

| Requirement | Required evidence |
| --- | --- |
| V001 | Every legal accepted width 0–6, alias class, independent shortage and admitted fault lane, with and without actual deterministic delivery. |
| V002 | Five ready classes, all 32 real port masks, three cluster skews, dependent/independent streams, and 1/8/32-edge finite withholding; exact compatible issue and fair-release drain. |
| V003 | One/four PRF banks, both namespaces, conflict degrees, constant/PRF/durable sources, one/two read ports, retained retry and finite late-data waits. |
| V004 | All six proper three-source partial masks, 1/8/32 waits, physical-generation reuse, survive/inclusive/full recovery, one/full window and simultaneous durable traffic. |
| V005 | Actual selected-unit chains of lengths 1/2/6, local/alternating homes where supported, two latency pairs, and independently checked transport deadlines. |
| V006 | Actual accepted ALU promise/data/cancellation; uncertain producers remain unready; occupied actual-backend promises and launched routes overlap head fault, replay and flush. |
| V007 | All 255 nonempty eight-producer subsets, one/two durable ports, age-qualified kill classes, delays, immutable holds, stale/duplicate responses and owner reuse. |
| V008 | Every physical bank/namespace, visible replica, collision class and generation; both replicas accept each legal durable broadcast, with exact invalid-mask control. |
| V009 | Queue balance and first-source locality under real skew, unavailable units, dependent and independent streams; every target reaches compatible execution after fair release. |
| V010 | The 1/2-search × 1/2-DTLB × 1/2-cache-port cube, independent limiting resources, load/store mixes, cold/warm accesses, retries and exact permission faults. |
| V011 | Address/data/consumer homes, readiness order, seven byte-overlap populations, three coherent outcomes, independently modeled bytes and head authorization. |
| V012 | Real same-edge miss merge or probe-safe miss, resolving store violation, load return, branch recovery and commit-ready completed head; age, completed state, pressure and probe products. |
| V013 | All 751 unchanged CPU13 outcome contracts mapped to 2,419 actual CPU14 executions, four-profile architectural comparison, original negatives and native coverage union. |
| V014 | Eleven actual occupied-core targets, two reset actions and three peer holds; old-response rejection; real small-tag provider recycling and held acknowledgments. |
| G001 | Every campaign above, native UVM closure, exact checker controls, actual-RTL bounded formal evidence, preserved historical gates and measured teaching report. |

The precise legal products and nonvacuity checks are executable in
[backend/reset domains](backend-reset-domains.md), the
[memory contract](memory-qualification-contract.md), the source manifests, the
[inherited mapping](inherited/README.md), and both formal case manifests. Nonexistent
fault lanes, multi-operation aliases at width zero/one, remote paths in a
single-home topology, and non-age recovery kill sets are excluded by interface
semantics. These exclusions do not remove the underlying required behavior.

## Evidence acceptance

Each native execution binds current sources, exact tool and binary identities,
compiler/lint command logs, seed, runtime arguments, expected exit and independent
checker output. A negative run must report its exact intended checker once and
cannot contain a positive completion or contribute coverage. Archives require an
exact member inventory and per-member hashes. Clean-checkout validation rechecks
the preserved bytes without needing old executable paths or installed tools.

Inherited simulation retains all original acceptance oracles and generated
native coverage counters, including zeros. Compact storage must reconstruct the
original raw database hash exactly. The separate width supplement changes only
external retirement/step controls and runs the original wide-straddle images;
its union must close every one of 144 ordinary bins in each profile. The native
CPU14 UVM campaign separately closes its own 2,434 ordinary bins. Illegal hits
remain zero and ignored bins remain separate.

The original component proof campaign and new actual-backend issue campaign are
distinct. Primary safety, reached cover goals and exact formal negatives are
reported separately from cursor or other auxiliary invariant lemmas. All primary
issue cases retain states 0–31 and their protected assertions. A derived model fact
may be imported only after source/model-bound proof against the original initial
and transition equations, with a meaningful failed-control witness. Host memory
or timeout exhaustion provides no proof credit.

Any solver state encoding must preserve every unknown bit and full register
width. Its range, identity on invariant states and independent corruption control
are checked separately. Every expanded original function is audited against its
unchanged source expression. Accepted covers and the duplicate-issue control must
also satisfy the untouched original initial/transition model with their complete
captured state values; a transformed-model trace alone earns no evidence credit.

Stage graduation recomputes these facts from real receipts. Every original
requirement receives an explicit observed-interaction certificate. The final
certificate binds the source tree, reports, preserved archives, ledger and
curriculum metadata. No missing run, self-edited status or absent witness can
become a passing requirement.

## Limits of the result

The contract does not establish arbitrary-width/capacity correctness, unbounded
whole-core liveness, full architectural certification, physical timing/area/power,
CDC/RDC sign-off, an arbitrary coherent-fabric implementation, or absence of timing
channels. Teaching IPC uses actual retired instructions, excluding the terminal
trap record, and reports cycles and accepted events in the declared digital model.
