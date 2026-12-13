# CPU25 hardware and software contract

## Platform

The baseline is CPU22 commit `6f9f5e03cb1907c19af8ea090d0b160dfca55e7e`. The [inheritance inventory](verification/origins.json) fingerprints 80 local RTL files. The [full list](rtl.f) contains 93 files, including two optional peripheral modules. [cpu25_system](rtl/cpu25_system.sv) instantiates local SMT2 tiles and the CPU25 coherent fabric. The supported tile counts are 4, 8, 16, 32 and 64. This campaign exercised 4, 8 and 64. Hart `h` belongs to tile `h/2` and domain `h/(T/2)` with integer division. The external integration supplies clocks, cold reset, interrupts, commit readiness, time, immutable instruction words and DRAM beats. Data and page walks share the coherent path.

The 16 MiB address range begins at `0x80000000`. Address bits 23 and 22 select one of four 4 MiB default controller windows. They also choose the home, optionally XORed with bits 5 and 4. Each of four homes has four sets of four 16-byte inclusive RRIP entries. Local directories record participating tiles and the modified copy. Every processor observes the four committed-write broadcasts. A read of a dirty line waits for its owner's response. An exclusive installation requires all relevant tile and domain acknowledgements. LR/SC reservations are per hart. A successful write cancels matching reservations.

The home retains the original tile and processor identifiers and map generation. A tile may occupy one request and a reserved response slot. Arbitration locks a home around one transaction. The global installation is the linearization point. A response can stay in a tile's reserved slot while the home processes a different transaction. Domain acknowledgements carry their dirty supply in the same ordered transfer. A probe or response never needs a free demand slot.

## Packet paths

| Channel | Producer and destination | Reserved state |
|---|---|---|
| 0 | Compute tile to home arbitration | Tile ID plus complete processor request |
| 1 | Home to requester | Tile, generation, original response and owner |
| 2 | Home to local directories | Home, domain mask, invalidate, slot and line |
| 3 | Local directories to home | Home, mask, dirty bits, line and 128 data bits |
| 4 | Writeback, fill or copy to I/O chiplet | One of five producers plus transfer |
| 5 | I/O chiplet to waiting producer | Producer index and 128 data bits |

[cpu25_bridge](rtl/cpu25_bridge.sv) rotates on grants. [cpu25_d2d_link](rtl/cpu25_d2d_link.sv) implements a fixed payload width `W` per channel. The frame fields in transmission order have widths 8, 32, 16, W and 16 for training epoch, logical sequence, payload length in bits, payload and CRC. The ACK has 8 epoch bits, 32 bits of cumulative next expected ID and a 16-bit CRC. CRC-16/CCITT-FALSE uses polynomial `0x1021`, initial state `0xffff`, high bit first, no reflection and zero final XOR. The length must equal W even if the CRC passes. The independent polynomial checker exercises each bit and a deliberate generator-multiple collision. CRC gives error detection with known limitations. It supplies no authentication.

The default forward issue interval is `ceil((W+72)/256)` clocks. Configurable flight latency defaults to two clocks. The width parameter controls the interval between launches. It does not model a physical serializer's first-bit to last-bit delay. The independent 56-bit ACK path has the same flight latency. A channel has four replay entries by default and one receiver holding register. Each channel runs in order with its own sequence, retransmission timer and error state. There is no cross-channel ordering guarantee. The replay depth is a power of two of at least two and the model supports positive widths and latencies with at most 1,024 bits per frame.

## Delivery, resets and failure

1. Admission stores the payload and assigns the next 32-bit sequence. The four low bits may wrap while the upper 28 distinguish old packets. Only a strictly advancing, current-epoch ACK at or below the transmitted frontier releases entries. The maximum sequence counter value stops new admissions. Draining at that value requests containment before identity reuse.
2. The receiver accepts its expected number only when its holding register can take it. A duplicate produces an ACK without delivery. A gap or damaged packet cannot advance the receive cursor. The sender retries from the oldest outstanding entry after `2 × LATENCY + DEPTH × beats + 8` active clocks without progress. Three retries are allowed after the initial attempt. A valid advancing ACK wins a simultaneous timeout.
3. Warm endpoint resets stop launches, clear in-flight pipes and retain replay bytes, receiver progress and any accepted endpoint word. That word may drain during retraining. One assertion interval increments the epoch once, including overlapped peer assertions. A new assertion during retraining starts another interval. Release requires four training edges. The next launch resumes at the oldest unreleased entry. Frames from a prior epoch cannot update a ledger.
4. [Always-on management](rtl/cpu25_sideband_mgr.sv) detects loss of either ledger, exhausted retries, attempted reuse after epoch 255 and sustained unavailability. Its 10-bit down counter starts at cold release and resets on an up edge. Sampling a saturated counter latches poison. From an established link this takes 1,024 consecutive down edges. The I/O watchdog separately faults an outstanding producer after 4,096 waiting fabric edges.
5. A terminal fault blocks new coherent admissions, prevents posting new replies and inhibits map publication. A previously posted reply can still drain. Outstanding writes may already have taken effect. The supervisor must stop processing, reconcile external state and cold-initialize the system. There is no transactional rollback. The test controls for delay, corruption and loss should be tied inactive in ordinary operation. Management and fault indication do not consume replay entries.

A cold reset requires a stopped system, initialized backing storage and both clocks running for reset sampling. The fabric clock must remain operational for its watchdogs. Warm link controls must never reset a FIFO pointer, processor, controller or retained ledger. The model excludes unilateral destructive resets, hot removal and indefinite receiver or shootdown stalls from successful progress. A permanently blocked endpoint may produce a declared fault.

## Clock crossing and controller service

[cpu25_tier_mgr](rtl/cpu25_tier_mgr.sv) places the timed memory controllers and service queues on `io_clk`. Packet arbitration and replay run on `clk`. Two four-entry [asynchronous FIFOs](rtl/cpu25_async_fifo.sv) cross requests and returns, with registered Gray pointers and two synchronizer stages per direction. The outbound word is 154 bits and the inbound word is 131 bits. Each word stays reserved until the other side consumes it and returns credit. The I/O reset releases through a local two-stage register. Controller and collision faults return through two fabric flops. Five producer reservations absorb concurrent replies. A producer cannot reuse its slot until its response arrives.

Physical integration must preserve the synchronizers, constrain Gray bus skew and delay to suit the faster clock, verify dual-clock RAM behavior and data settling before read, and qualify reset distribution, clock stops, metastability and fault capture. The [connectivity check](verification/formal/structure.py) inspects the elaborated synchronizers, resets and memory ports. Its injected bypass must fail. The [bounded FIFO check](verification/formal/crossing.py) treats a step as either edge, both edges or neither. These checks cover specified digital behavior only.

## Tier changes and protection

Controllers 0 and 1 serve the fast tier. Controllers 2 and 3 add twelve I/O edges of delay and four cooldown edges per controller by default. Every controller reserves 16 MiB of backing space so that an architectural page has a disjoint slot at each possible destination. Moving pages changes placement, never architectural capacity. The 16-entry associative override table records a 4 KiB page, controller and write restriction. An unsupported removal, full table for a new entry or exhausted 16-bit generation rejects a command.

The processor wrapper stops dispatch, lets old instructions and page walks finish and then submits the request. The [manager](rtl/cpu25_migrate.sv) drains outstanding traffic, recalls all resident slots, completes dirty writebacks and copies 256 ordered 16-byte lines when the controller changes. It waits for all current-generation translation acknowledgements and transport drain before publishing the new mapping. A permission change uses the barrier even without a copy. An old backing slot cannot serve the page until the next complete copy into that slot. A coordinated restart preserves mappings. Link retraining is a separate operation.

The [device profile](tb/cpu25_device_tb.sv) assigns slot 3 on a four-slot fabric to [cpu25_device](rtl/cpu25_device.sv). Trusted configuration binds an 8-bit requester, one IOVA page, one physical page, the current generation and write permission. The device accepts only aligned 64-bit accesses. A shootdown revokes the binding and waits for outstanding replies before acknowledging. Successful replies queue a separate replay-protected 40-bit interrupt carrying the device and ticket. This is a limited I/O translation profile. Full CPU23 translation and CPU24 accelerator traffic await the cumulative integration.

## Firmware view

The kernel retains the pinned CPU22 topology, device tree and boot ABI. Firmware can attach [cpu25_telemetry](rtl/cpu25_telemetry.sv) to the exported fabric status as shown in the device test. The independent read-only index returns 32-bit words. The current Linux image does not map these registers. Counters wrap modulo 2³². Collect deltas over bounded intervals and sample quiescent state for an internally consistent snapshot.

| Word index | Contents |
|---|---|
| 0, 1, 2 | Signature `0x43505519`, four bytes for tiles/domains/tiers/channels, then width in the high 16 bits and extra delay and cooldown in the low two bytes |
| 3 | Fault at bit 31 and map generation at bits 15 through 0 |
| 4, 5, 6 | Default fast base, capacity base and bytes per tier |
| 7 through 11 | Fast transfers, slow transfers, reads, writes, copied lines |
| `16 × (channel + 1)` | Up, empty and poison in bits 0 through 2, epoch in bits 3 through 10 |
| Channel offsets 1 through 6 | Admitted, delivered, launched frames, repeated frames, frame errors and duplicates |
| Channel offsets 7 through 12 | Bad ACKs, retrains, busy slots, peak replay fill, ACKs sent and transmitted bits |

Unused locations read zero. A frame error count includes stale epochs and length mismatches. Tier counts describe controller transfers, so directory hits and copy traffic must be distinguished before estimating application placement.
