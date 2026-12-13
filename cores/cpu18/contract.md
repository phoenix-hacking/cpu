# CPU18 implementation contract

## Two executable boundaries

[The system](rtl/cpu18_system.sv) instantiates eight [processors](rtl/cpu18_processor.sv). Each tile contains two independent architectural contexts, four retirement lanes per hart, a shared arithmetic cluster, a shared memory port and locally compiled scalar, floating-point and vector hardware. The CSR read of `mhartid` returns twice the physical tile index plus the local hart bit. The processor wrapper flattens retire events into eight lanes per tile. Hierarchical compilation reuses the generated processor code while preserving eight distinct sets of state.

[The coherence subsystem](rtl/cpu18_core.sv) is the smaller RTL top for protocol experiments. It has eight independent tile ports and eight homes. Three-agent experiments drive only ports 0–2. CPU18 uses the same eight-home RTL at both scales. No other stage directory is a build input.

| Physical addresses | System behavior |
|---|---|
| `0x80000000–0x80000fff` | Immutable instruction page, supplied as one aligned 64-bit word per tile per cycle. The reset PC is the first byte. |
| `0x80001000–0x80001fff` | Coherent data page, 256 lines of 16 bytes. Ordinary loads and stores select a 64-bit half and use byte strobes. |
| Other addresses or unsupported request kinds | Local error response. The bridge supports no atomic memory commands, devices or Linux memory map yet. |

The tile memory concentrator reserves four entries per hart. The outer bridge accepts one outstanding request per tile, saves its full local identity and half selector, and restores the local tag on return. A wrong tile, hart, epoch, low ticket byte or unexpected retry raises a fault. The directory can also operate independently with a queued demand behind a stalled response. The direct test agents exercise that extra occupancy.

## Addressing and data ownership

Let L be the 8-bit line number within the data page. Reset selects either `L[2:0]` or `L[2:0] XOR L[7:5]` for the home. Each home uses `L[4:3]` for its four direct-mapped slots and `L[7:3]` for 32 backing words. Given a home and the upper five bits, either mapping uniquely determines the low three bits. Each private L2 has a four-line bank per home, or 512 bytes per tile. The distributed LLC holds 32 data lines total, with 32 separate directory slots. Each directory entry records one valid bit, an eight-bit line number, eight tile sharer bits, one modified bit and three owner bits.

An absent line has no tracked private copy. A shared line has clean readers, possibly none. A modified line has exactly one writable tile, with its bit as the sole sharer. In that state backing RAM and a resident LLC snapshot can be stale. Only the recorded owner or its captured probe data can supply modified bytes.

| Request | Required action before publication | Result |
|---|---|---|
| GetS | Fetch a remote modified copy, acknowledge its downgrade and restore backing RAM | Add a clean reader. A hit by the current writer keeps write permission. |
| GetM | Invalidate all other copies and recover dirty bytes from a different writer | Merge strobes on the selected half and install one writer. The sibling of the writer also gets a replay snoop. |
| PutS or PutM | Probe any matching requester copy. Recover data if that requester actually owns it. | Remove that copy. An obsolete withdrawal has no effect on a successor's ownership. |
| Drop data | Clear a matching LLC data entry | Retain all permission metadata and private copies. |
| Recall | Collect all acknowledgements and any dirty data | Update backing memory and remove the directory entry and LLC copy. |
| Conflicting allocation | Complete recall of the old line in the same slot | Install the requested line. Any writeback and eviction snoop address the victim. |

The [private bank](rtl/cpu18_l2_private.sv) revokes or downgrades permission at probe acceptance and retains a snapshot. Dirty data can go to the requester's forwarding register or to a home register. The [directory](rtl/cpu18_directory.sv) waits for the required data and all acknowledgements in either case. Each home has one [transaction slot](rtl/cpu18_dir_mshr.sv), so different slots at a single home also serialize. Per-home round robin selects a requester. A second round robin publishes at most one home per clock to the common snoop bus. Publication is the serialization point for the tested per-line operations.

## Flow control and lifetime

Each [endpoint](rtl/cpu18_endpoint.sv) has a demand slot and a separate active or completed response reservation. A ready/valid handshake accepts an operation. A blocked try-only request can end with a retry before launch. An ordinary request waits for service. Probe, acknowledgement and dirty-data traffic use separate storage and can drain with all demand slots and response sinks blocked. An accepted response stays stable until consumed. Progress assumes continued clocking, eventual service on every required channel, and eventual response acceptance. The 512-cycle watchdog is a limit for these tests.

A launched transaction has an epoch, generation, two-bit transaction ID, home, requester, line, tag and hart. Each home issues serial numbers 0 through 262142. The low two bits wrap while the high sixteen advance. At all ones the home refuses new launches and the endpoint returns retries for subsequent requests. The integrated system flags exhaustion. No test assumes that a wrapped generation is safe. Cold restart requires a fresh epoch and external removal of old traffic before any epoch reuse.

The replay port substitutes a response for one cycle. A response must match the full live key and an outstanding source whose probe was accepted. A matching source is trusted to return correct data. In the integrated system replay is tied off. The directed tests inject stale and duplicate traffic at the subsystem boundary.

Reset samples the mapping and epoch and clears the entire machine, including backing RAM. Use it only at cold initialization or between independent, drained tests. Live reset, independent tile removal, recovery of dirty state, cross-address architectural ordering and Linux execution remain outside this evidence.
