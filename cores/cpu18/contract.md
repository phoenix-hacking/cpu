# CPU18 implementation contract

## Two executable boundaries

[The system](rtl/cpu18_system.sv) instantiates eight [processors](rtl/cpu18_processor.sv). Each tile contains two independent architectural contexts, four retirement lanes per hart, a shared arithmetic cluster, a shared memory port and locally compiled scalar, floating-point and vector hardware. The CSR read of `mhartid` returns twice the physical tile index plus the local hart bit. The processor wrapper flattens retire events into eight lanes per tile. Hierarchical compilation reuses the generated processor code while preserving eight distinct sets of state.

[The coherence subsystem](rtl/cpu18_core.sv) is the smaller RTL top for protocol experiments. It has eight independent tile ports and eight homes. Three-agent experiments drive only ports 0–2. CPU18 uses the same eight-home RTL at both scales. No other stage directory is a build input.

| Profile | Physical addresses | Behavior |
|---|---|---|
| Default | `0x80000000–0x80000fff` | Immutable instruction page, one 64-bit word per tile per cycle. Reset starts at the first byte. |
| Default | `0x80001000–0x80001fff` | Coherent data page with 256 lines of 16 bytes each. |
| `LARGE=1` | `0x80000000–0x80ffffff` | A 16 MiB coherent data aperture and a separately supplied immutable instruction image at the same physical addresses. The platform must initialize RAM before releasing reset. |
| Either | Outside the specified region | Local error response. There is no device model. |

The small profile uses the byte offset within the data page. The large profile retains all 24 offset bits, including for page-table reads. Code must stay immutable. This experiment excludes self-modifying code, instruction-side coherence and DMA.

The tile memory concentrator reserves four entries per hart. The outer bridge accepts one outstanding request per tile, saves its full local identity and half selector, and restores the local tag on return. A wrong tile, hart, epoch, low ticket byte or unexpected retry raises a fault. The directory can also operate independently with a queued demand behind a stalled response. The direct test agents exercise that extra occupancy.

## Addressing and data ownership

Let L be the 20-bit line number in the data aperture. Reset selects either `L[2:0]` or `L[2:0] XOR L[7:5]` for the home. Within each home `L[19:3]` selects one of 131,072 backing lines in the large profile. The small profile uses `L[7:3]` and the upper bits are zero. The home and backing index together reconstruct the entire address.

Each home normally indexes four slots using `L[4:3]`. Each tile has four private lines per home, or 512 bytes total. The distributed LLC holds 32 lines with separate directory records. Each record uses 33 bits for validity, a 20-bit line tag, eight sharer bits, a modified bit and three owner bits. That gives 1,056 stable metadata bits, excluding the LLC tags, replacement machinery and transient state. The 16-slot experiment forces the high slot bit low for the directory, private banks and LLC. It changes effective data capacity too. The same arrays remain allocated.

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

## Atomic operations

The [package](rtl/cpu18_pkg.sv) implements swap, add, XOR, OR, AND, signed min/max and unsigned min/max. An RMW obtains exclusive access and uses the most recent 128-bit line. At a single home publication it returns the old data to the bridge and installs the merged data. The operation selects either 32-bit word or the full 64-bit half. The other bytes survive unchanged. The architecture test uses ordered doubleword RMWs. The directory tests exercise both widths and the Linux startup lottery and barrier exercise word operations.

Each hart owns one reservation. A published LR records its byte address and width mask. An SC compares both at launch at the selected home, which serializes all subsequent writers to the line until publication. A mismatch finishes without a probe or store. Success writes once. Both consume the reservation. Any published write to the 16-byte line cancels all reservations for that line. A trap, MRET, SRET or coordinated restart clears the affected reservations. Fences alone leave them intact. Direct agents must issue well-formed requests and serialize their own atomic sequence.

## Two kinds of reset

Cold initialization samples the home map, capacity mode and epoch, clears cache state and resets the small backing store. It discards outstanding work and is only valid before operation or between independent drained trials. The large RAM has no hardware clearing loop.

A live restart is global. Request it on a rising edge with `restart_i && restart_ready_o`. Keep supplying clocks, commit grants, probe returns and response acceptance until `restarted_o`. In the system, the controller stops new instruction admission and waits for all eight tiles and their bridges to drain. At the fabric interface it closes demand admission on the accepting edge and drains all accepted work, including stalled returns. It increments the epoch once, resets per-home serials, clears reservations and preserves private dirty copies, directory ownership, LLC contents, backing RAM and cumulative counters. All contexts restart from the reset PC. Late packets from the prior epoch cannot complete new work. A restart is refused at epoch `0xffff`. Independent hot removal and arbitrary live assertion of cold reset are outside the contract.
