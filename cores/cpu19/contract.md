# CPU19 implementation contract

## Physical network

[CPU19](rtl/cpu19_core.sv) uses a single clock. Node number is four times row plus column, increasing to the east and south. The 4×4 mesh has twelve horizontal and twelve vertical neighbor pairs. Each directed link can launch one flit per cycle. The five router outputs are west, east, north, south and local. Addresses 16–31 are rejected at admission. The switch routes horizontally to the destination column and then vertically. A self packet only uses local resources.

A [flit](rtl/cpu19_pkg.sv) carries a 64-bit data word plus the complete header, VC, word index and first/last flags. Packets contain one to four words. The header carries source, destination, type, domain, local hart, epoch, a four-bit low transport ID and 16-bit generation, a two-bit coherence ID and 16-bit generation, and length. Each VC has its own serializer and reassembly slot. The local interface can accept one message per available VC on a cycle. Only one local ejection flit can win per cycle. Separate input VC read ports can serve different outputs concurrently. A blocked VC cannot freeze arbitration for another eligible VC.

| VC | Network types | Current system use |
|---:|---|---|
| 0 | Read, write, walk | Reads, writes, page-table fetches, LR/SC and AMOs |
| 1 | Probe | Downgrade or invalidate a tracked copy |
| 2 | Ack, dirty | Clean acknowledgements, dirty data returns and grant receipts |
| 3 | Grant, IRQ | Line grant with old data or interrupt mask |

The page-table walker marks its non-atomic reads in the otherwise unused AMO field. VC0 routes these WALK packets to ordinary coherent homes. An interrupt writer sends a 24-bit level mask on VC3 to one tile, 12 bits per hart. The destination consumes this mask without requiring an outstanding memory request. The test checks delivery to the interrupt input. A board interrupt controller and device timing lie outside this profile.

The mesh validates source, endpoint range, type, VC, length and zero padding above the last used word. Invalid offers handshake into a held error header with independent error backpressure. The trusted links do not corrupt flits. A malformed internal fragment raises a sticky fault, discards the partial message and drops through its tail. Recovery from a missing tail requires cold reset.

## Following a flit

For a transfer from 3 to 12, the route visits 3, 2, 1, 0, 4, 8 and 12. A four-word message under zero load arrives 18 cycles after acceptance. The adapter buffers a complete request. A header reserves an output VC for its input, and the tail releases it. A waiting contender can inherit that reservation on the tail edge. The next packet launches no earlier than the next cycle. Other VCs may interleave. At a stalled edge the registered flit stays stable. Local error and completed message slots retain their contents through a stall.

[Router](rtl/cpu19_router.sv) queues are four deep. A comparison instantiates two-deep queues too. The pointer convention requires power-of-two depths of two or four. Other dimensions, widths and VC counts are outside the measured profile. Each [link](rtl/cpu19_link.sv) has one shared elastic pipeline slot and separate return counters per VC. For each real directed edge and VC the following sum must equal four every cycle.

- Sender credits available for launch
- One if the pipeline slot carries this VC
- Occupied entries of the downstream input VC
- Released slots awaiting credit return

Launch consumes one credit. Movement into the receiver converts a pipeline charge to a FIFO entry. Dequeue moves the charge into the return counter. Refund makes the credit available on the following cycle. A simultaneous launch and refund leave the sender balance unchanged. Return gating can delay a credit independently of forward movement. Reinitialize both ends together before traffic. Cold reset clears all live state. Use the warm protocol below for live changes.

## Progress assumptions

The [switch](rtl/cpu19_switch.sv) rotates across eligible VCs per flit, then across input ports per packet. For a continuously eligible class with five continuously supplied contenders, four older packets can precede the next head. With four words per packet that is at most 16 other flits of that class. A class with service opportunity on every turn can be passed by at most three other classes between wins. The bound assumes a reserved packet supplies its remaining words, the link advances, credits return and the downstream sink accepts. It does not bound arbitrary wall-clock stalls.

[The graph check](verification/dependency.py) constructs 1,024 ordered XY paths with distinct injection and ejection resources per VC. A link resource denotes its downstream FIFO including any slot reserved in flight. The resulting graph has 320 vertices and 720 unique dependencies. A topological sort must succeed. Horizontal channels never depend on a prior vertical traversal and neither axis reverses. The check applies to network resource ordering only. It excludes controller dependencies, reset, and arbitration liveness.

## Coherent platform

[The system](rtl/cpu19_system.sv) has 16 processors, two architectural contexts per processor, four retirement lanes per hart and a five-bit physical hart identity. The small profile uses an immutable 4 KiB instruction page at `0x80000000` and a 4 KiB data page at `0x80001000`. With `LARGE=1` the loader initializes a 16 MiB RAM aperture at `0x80000000` and a separate immutable instruction view. Each bank contains 65,536 lines of 16 bytes. Software that modifies executable code is outside the profile.

Address bits 7–4 select the home, 11–8 select a directory record and 23–12 form its tag. Each [home](rtl/cpu19_home.sv) handles one transaction at a time. One stable record has a 16-bit sharer set and at most one modified owner. Private shadows use the same tag and index. A collision first invalidates the old copies. A dirty victim updates the old bank address while a register preserves the incoming line. The home waits for all replies before publishing new metadata. A read of a modified line obtains the current data from the owner. Writes invalidate all cached copies, including local siblings, and merge byte strobes. The home waits for a receipt after processor acceptance.

The requester holds one full CPU identity and one return slot per tile. Each hart has one LR address and size. The serialized home tracks reservation bits per record. SC requires agreement at both ends. A competing write or eviction revokes the home reservation. An SC attempt consumes the requester reservation even on failure. The tile also clears it on a trap or privilege return. Failed SC skips probes, installation and stores. Supported atomic read-modify-write functions are add, swap, xor, or, and, signed min/max and unsigned min/max, in both word lanes and at doubleword width.

## Drained retraining

A [warm request](rtl/cpu19_retrain.sv) stops new processor work and interrupt admission. Existing work can still issue its remaining probes, data, grants and receipts. All tiles must quiesce and every home, adapter, link, release path, packet lock and queue must empty. One edge resets the network, clears reservations and transport serials, and increments the wire epoch. Register context, stable copies, dirty data, backing RAM and inner processor identities survive. A training mask holds admission closed until all 16 nodes are ready. Training may block indefinitely if a node never acknowledges. The wire epoch starts at 19 and cannot wrap. Limit each epoch to fewer than 262,143 transactions per home and 1,048,575 requests per bridge. Drain before exhausting those counters.

The guarded network compares the epoch before accepting a saved transfer at a physical edge. The restart bench injects previously observed fragments and release pulses at that boundary. The synchronous system ties the replay inputs inactive. Live pop pulses cannot cross the drain barrier. This contract covers delayed old-epoch traffic, with no current-epoch duplication, arbitrary corruption, unilateral hot reset or asynchronous clock crossings.

## Controller dependencies

The [combined graph](verification/wave3/audit.py) adds three resources per tile to the XY graph. An ejected request waits for a home. A home can wait for probe or grant injection, or for an acknowledgement at the return endpoint. A probe waits for the reply slot. A grant has a reserved processor return, whose receipt can wait for the same reply slot. The slot waits for VC2 injection. VC2 ejection consumes returns independently of request capacity. IRQ delivery terminates locally. These dependencies produce 368 vertices and 848 edges. The checker reconstructs the graph and requires an acyclic ordering.

Liveness also requires eventual link advance, credit refunds, consumer service, finite interrupt offers and fair arbitration. Every in-flight flit has reserved downstream space. The shared link register can wait for link advance independently of downstream allocation. The graph checks the declared resource order. It cannot establish the absence of every possible implementation bug.
