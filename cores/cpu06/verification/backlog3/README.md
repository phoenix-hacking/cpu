# CPU6 third backlog batch

Seven existing CPU6 requirements are qualified here. Both original harts, the
private MSI caches and shared fabric/L2 remain production source. Every expected
byte comes from the independent accepted-operation ledger or an independent
architectural retirement model. Passing these finite requirements does not close
the still-open formal, full-stage, external firmware or OS obligations.

## Original requirement mapping

| Requirement | Measured evidence |
|---|---|
| CPU06-V003 | 180 concurrent-request cells: six legal initial private permission pairs × read/read, write/write, read/write, write/read or atomic/atomic request pairs × both round-robin winners × three response-hold bins. Another 360 cells cross those same initial states/pairs/winners with first/second refill-beat errors and the three holds. The failed first contender has no architectural effect, the queued peer completes, and reissuing the failed operation succeeds. |
| CPU06-V004 | 144 real L1 command/response cells: PEEK/SHARE/INVALIDATE probe × refill/eviction/store/replacement command × prior clean/dirty permission × old/replacement tag × three held-response intervals. Queued probes cannot be admitted before the first owner acknowledges; they then observe the committed current tag/data. Concurrent fabric experiments separately retain actual visited transient phases for every initial-state/request-pair/winner/hold cell. |
| CPU06-V005 | 108 request-ID wrap cells and 108 completed-ID reuse cells: hart0/hart1/DMA × three reuse gaps × three final-response holds × `fffe/ffff/0000/0001`. Four negative-agent runs inject a wrong ID, an impossible SC-success type, a duplicate captured old response and a delayed captured old response during a new downstream owner. All fail at the exact production L2 response-identity assertion. |
| CPU06-V010 | 144 CPU/DMA ownership cells: either CPU × both directions × unrelated cache invalid/shared/dirty state × first/last valid aperture address or forbidden RAM/IPI region × three holds. The uncached transfer returns the producer's exact bytes, cannot allocate a private line, and invalid DMA cannot modify protected state or raise an IPI. |
| CPU06-V011 | 54 quiesce-arrival cells and 12 joint-reset cells. Both target harts cross invalid/shared/dirty ownership, a peer's pending/accepted/final-response phase and response backpressure. The peer accesses the target line, including dirty interventions. A held successful quiesce acknowledgment blocks target readmission while the peer remains usable. Four full-core warm resets then verify actual architectural reset and restart, dirty value preservation, peer progress and cumulative atomic work. |
| CPU06-G005 | A separate L1 RTL mutation publishes a pending change before response acknowledgment. The ordinary independent ownership checker detects the premature state change. The identical positive command matrix passes with production RTL. Original and mutant source, command, build input, executable identity and exact failing diagnostic are archived. |
| CPU06-G006 | A controlled 64-read stream compares retained local copies with legal quiesce-based local-cache removal. Both produce signature 2688; actual local-hit counts are 64 versus 0. Read latency is measured separately from maintenance overhead. A second experiment presents the same 24 writes serially or simultaneously through all three masters; the monitor observes offered load 1 versus 3 and accepted ownership bounded at one, with exact final data. |

The six legal initial pairs are I/I, S/I, I/S, S/S, M/I and I/M. The ordinary
AMO/AMO case deliberately targets a colliding tag so replacement and dirty
victim movement are included. Fault/retry cases use a fresh colliding line:
read errors cannot occur on a completed cache hit with no external request.
Every actual transaction and every visible private cache entry is checked for
latest value and the single-writer/multiple-reader rule on every relevant edge.

There are 966 fabric cells, 144 L1 probe cells, four warm-reset cells and four
resource-experiment cells per schedule. Each stage runs both
`MAX_DELAY=0,SEED=1` and `MAX_DELAY=7,SEED=42`; explicitly held responses use
0/3/13 cycles and L1 command holds include at least one occupied cycle. The five
fabric controls and one L1 RTL control contribute rejection evidence only.

## Contract restrictions and reachability

The fabric accepts one global coherence transaction at a time. There is no
independent asynchronous probe ingress, directory retry/NACK channel, speculative
store buffer, or simultaneous second accepted coherence owner. A queued peer
request remains at the upstream boundary while refill, dirty transfer or response
ownership is active. The actual transient traces and L1 handshake matrix verify
this serialization; treating a queued probe as already acknowledged would be an
invalid test protocol. Error handling returns an error response; the retry in
these tests is a new legally accepted request after the failed owner completes.

The L1 command matrix checks the implemented endpoint semantics directly.
INSTALL_S models refill publication, INVALIDATE eviction removal, INSTALL_M an
updated store line, and an INSTALL_M with a colliding tag replacement. There is
no claim that independently driving those commands implements a concurrent
multi-MSHR cache, or that the test proves unbounded coherence liveness.

Requester IDs are 16-bit values retained with the sole outstanding owner. They
may wrap or be reused only after the previous owner completes. The tested
logical generations are these completed ownership intervals, not an invented
hardware epoch field. The negative agents replay an actually captured old
response during a different live downstream owner. The contract does not admit
unbounded arbitrary stale responses with identical recycled tags or pre-reset
responses surviving a joint reset; an ID-only channel cannot disambiguate such
unsupported traffic.

DMA is limited to `0x20000000`–`0x20003fff`. Neither CPU nor DMA caches this
aperture. Unrelated dirty cache state is crossed deliberately, while DMA into
cacheable RAM or software-interrupt registers is rejected. Coherent DMA snooping
and arbitrary cached-buffer maintenance remain outside the platform contract.

Warm hart reset occurs only after successful quiescence while quiesce remains
asserted through the reset interval. Full-core tests use real software-generated
dirty values, independent per-hart retirement models, active peer interrupts and
loads, and restarted atomic work. Joint cold reset cancels the endpoint and all
cache ownership; it has no promise of dirty data persistence. Its two gap bins
are fresh-epoch idle gaps of one/seven cycles following joint reset, not additional
claims about asynchronous reset timing.

## Evidence and reproduction

Fresh execution requires the repository's pinned Verilator and C++20 toolchain:

```sh
python3 tools/cpu04-06-backlog3.py run --cpu 6 --verilator /path/to/verilator --jobs 1
python3 tools/cpu04-06-backlog3.py record --cpu 6
```

A committed archive can be checked without the original simulator, solver,
build directory or UVM installation:

```sh
python3 tools/cpu04-06-backlog3.py check --cpu 6
python3 tools/cpu04-06-backlog3.py self-test
```

The retained build logs, exact source lists, pre-build input receipts, compiler
and link commands, successful exit codes and executable hashes bind execution
provenance. Raw run headers independently repeat the complete command and binary
hash. Archive checks reparse all cells and negative diagnostics and validate the
full ledger-to-evidence mapping. Corruption tests reject incomplete matrices,
stale fingerprints, command/binary substitution and unrelated negative failures.

The new dirty-data observer control is gated to a response class whose returned
value the independent checker actually consumes. Otherwise an intervention on a
write could consume the injection without exercising the data checker. This is
a correction to test stimulus, not a production RTL repair or an additional
closed requirement.
