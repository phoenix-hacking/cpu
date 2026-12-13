# CPU19 implementation contract

## Physical network

[CPU19](rtl/cpu19_core.sv) uses a single clock. Node number is four times row plus column, increasing to the east and south. The 4×4 mesh has twelve horizontal and twelve vertical neighbor pairs. Each directed link can launch one flit per cycle. The five router outputs are west, east, north, south and local. Addresses 16–31 are rejected at admission. The switch routes horizontally to the destination column and then vertically. A self packet only uses local resources.

A [flit](rtl/cpu19_pkg.sv) carries a 64-bit data word plus the complete header, VC, word index and first/last flags. Packets contain one to four words. The header carries source, destination, type, domain, local hart, epoch, a four-bit low transport ID and 16-bit generation, a two-bit coherence ID and 16-bit generation, and length. Each VC has its own serializer and reassembly slot. The local interface can accept one message per available VC on a cycle. Only one local ejection flit can win per cycle. Separate input VC read ports can serve different outputs concurrently. A blocked VC cannot freeze arbitration for another eligible VC.

| VC | Network types | Current system use |
|---:|---|---|
| 0 | Read, write, walk | Coherent reads, writes and AMOADD.D |
| 1 | Probe | Downgrade or invalidate a tracked copy |
| 2 | Ack, dirty | Clean acknowledgements, dirty data returns and grant receipts |
| 3 | Grant, IRQ | Full-line grant with old data |

Walk and interrupt packets are tested in mesh traffic. Device delivery and page-table traversal are outside this system profile. The mesh validates source, endpoint range, type, VC, length and zero padding above the last used word. Invalid offers handshake into a held error header with independent error backpressure. The trusted links do not corrupt flits. A malformed internal fragment raises a sticky fault, discards the partial message and drops through its tail. Recovery from a missing tail requires cold reset.

## Following a flit

For a transfer from 3 to 12, the route visits 3, 2, 1, 0, 4, 8 and 12. A four-word message under zero load arrives 18 cycles after acceptance. The adapter buffers a complete request. A header reserves an output VC for its input, and the tail releases it. A waiting contender can inherit that reservation on the tail edge. The next packet launches no earlier than the next cycle. Other VCs may interleave. At a stalled edge the registered flit stays stable. Local error and completed message slots retain their contents through a stall.

[Router](rtl/cpu19_router.sv) queues are four deep. A comparison instantiates two-deep queues too. The pointer convention requires power-of-two depths of two or four. Other dimensions, widths and VC counts are outside the measured profile. Each [link](rtl/cpu19_link.sv) has one shared elastic pipeline slot and separate return counters per VC. For each real directed edge and VC the following sum must equal four every cycle.

- Sender credits available for launch
- One if the pipeline slot carries this VC
- Occupied entries of the downstream input VC
- Released slots awaiting credit return

Launch consumes one credit. Movement into the receiver converts a pipeline charge to a FIFO entry. Dequeue moves the charge into the return counter. Refund makes the credit available on the following cycle. A simultaneous launch and refund leave the sender balance unchanged. Return gating can delay a credit independently of forward movement. Reinitialize both ends together before traffic. Cold reset clears all live state. The present implementation has no live retrain protocol.

## Progress assumptions

The [switch](rtl/cpu19_switch.sv) rotates across eligible VCs per flit, then across input ports per packet. For a continuously eligible class with five continuously supplied contenders, four older packets can precede the next head. With four words per packet that is at most 16 other flits of that class. A class with service opportunity on every turn can be passed by at most three other classes between wins. The bound assumes a reserved packet supplies its remaining words, the link advances, credits return and the downstream sink accepts. It does not bound arbitrary wall-clock stalls.

[The graph check](verification/dependency.py) constructs 1,024 ordered XY paths with distinct injection and ejection resources per VC. A link resource denotes its downstream FIFO including any slot reserved in flight. The resulting graph has 320 vertices and 720 unique dependencies. A topological sort must succeed. Horizontal channels never depend on a prior vertical traversal and neither axis reverses. The check applies to network resource ordering only. It excludes controller dependencies, reset, and arbitration liveness.

## Coherent program profile

[The system](rtl/cpu19_system.sv) instantiates 16 processors with two architectural contexts each, four retirement lanes per hart and a five-bit physical hart identity. Each tile uses a local 4 KiB instruction ROM starting at `0x80000000`. Data accesses target the 4 KiB page at `0x80001000`. The low four bits of the 16-byte line number select the home, and the next four select one of 16 records at that home. There is space for every page line, so no victim protocol is exercised.

[The home](rtl/cpu19_home.sv) serializes one transaction at a time, tracks 16 possible sharers per line and maintains a dirty-owner invariant. Each tile retains private data by line number. A read of a modified line obtains the latest bytes from the owner. A write probes every recorded copy including local siblings, merges the selected strobes and leaves a single dirty owner. AMOADD.D returns the previous doubleword. A probe for dirty data carries its acknowledgement in the data return. The home waits for a receipt after processor acceptance before serving the next request. Request, probe, return, grant and receipt messages traverse the mesh, including self traffic.

The bridge retains one outstanding CPU identity per tile. Transport generations and per-home serials must stay below exhaustion in this epoch. Other atomics, LR/SC, external interrupt delivery, eviction, larger RAM, virtual memory workloads and live restart remain to be qualified. CPU18's stand-alone results are preserved separately.
