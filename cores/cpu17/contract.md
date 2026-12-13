# CPU17 Wave 3 implementation contract

The measured profile has one physical core and two hardware threads. Each hart has four-wide dispatch and retirement, an eight-entry private ROB, independent register maps, privilege state and a 256-bit architectural vector register file. Hart IDs are 0 and 1. Both start at 0x80000000 in M mode. The private-provider tests select instruction images by hart. The system RAM tests use one physical image. A shared on-chip memory window supports coherent communication between the two harts and an external writer. Other writable addresses must remain private unless the system supplies a separate coherence mechanism. The kernel-only qualification covers early two-hart Linux startup.

## Configuration

The default `SHARED=1, SYSTEM_RAM=0` build routes non-instruction addresses 0x80000400 through 0x800007ff to an internal 1 KiB data RAM. Instruction reads always go to the external port. Reserve the window when mapping programs and avoid code/data aliases. The window has no initial contents guarantee. Reset and mode changes invalidate private ownership, caches and reservations while preserving the RAM. Initialize it through the peer port or with program stores. Software that reassigns memory to another domain must clear it first.

With `SHARED=1, SYSTEM_RAM=1`, addresses 0x80000000 through 0x80ffffff share one 16 MiB bank. Instructions, scalar and vector data, atomic operations, and page walks use the same home and 21-bit word index. The peer address port also grows to 21 bits. Higher addresses and lower addresses use the external bus. The tests treat any external transfer as a failure. The general RAM option describes a behavioral array. SRAM mapping and timing remain unqualified. The probes cover data coherence. Executable code is immutable during these tests.

Linux uses this configuration with `SPECULATE=0`, two harts, no runahead and no interrupts. A reset-time RAM load places the machine stub at 0x80000000, the linked Image at 0x80200000 and the two-CPU FDT at 0x80e00000. The boot stub executes on each hart, reads mhartid, passes the FDT, grants PMP access, delegates exceptions and enters supervisor mode. Both harts execute the Linux spinwait election. The bench delays one commit port for the first 639 active cycles to vary the winner. The early kernel probe publishes the kernel mapping and a secondary stack and task pointer before ordinary scheduler initialization. Both harts exchange messages, use their own vector state, and enter WFI. No initramfs, userspace, device discovery, scheduler or ordinary late CPU hotplug path is exercised.

The earlier program, reset and control sweeps explicitly build `SHARED=0` with the private provider and one transaction per hart. The new two-hart programs use `SHARED=1`, `SPECULATE=1` and four transport credits per enabled hart. Both variants use the same dispatch, execution and retirement RTL.

| Input sampled on cold reset | Meaning |
|---|---|
| `smt_enable_i` | Enable both harts. Otherwise select the sole active hart with `solo_hart_i`. |
| `tuning_i[0]` | Select round-robin fetch when set. The default uses ROB occupancy on the first contested grant. |
| `tuning_i[1]` | Cap each hart at half of each budget while both are enabled. The default protects minimum reservations. A solo hart can use the full credit budget under either setting. |
| `tuning_i[2]` | Permit runahead on either hart in the shared configuration, subject to the private policy CSR and entry checks. |

A management switch preserves the tuning bits and selects hart 0 if it installs solo mode.

## Dispatch and recovery

[The shared pool](rtl/cpu17_pool.sv) admits an in-order prefix per hart. A reservation belongs to an epoch, hart, 64-bit lifetime token and resource mask. The allocator computes the surviving set before proposing new slots, first for the preferred hart, then for its sibling. Only actual backend allocations consume slots. Each budget covers outstanding instructions from dispatch through retirement or squash. This conservative rule may keep credits longer than physical occupancy. Unused headroom above both minima can move between harts. Physical storage remains private.

| Admission class | Total credits | Reserved per enabled hart | Charged operations |
|---|---:|---:|---|
| ROB | 8 | 2 | All dispatched instructions |
| Issue queue | 6 | 2 | Nonfaulting, nonserial instructions |
| Physical destination | 6 | 2 | Renamed integer or FP destinations |
| Load/store queue | 6 | 2 | Ordinary scalar loads and stores |
| Miss handling | 4 | 1 | Ordinary scalar loads, conservatively including hits |
| Vector queue | 4 | 1 | Nonfaulting vector instructions |

The ceiling for one hart is the budget minus the greater of the enabled sibling's reservation and actual usage. An inactive but enabled sibling still has a reservation. A disabled sibling has none. Slot reuse on a release edge uses the old identity for the release and the newly issued token for the next owner. A private queue can deny a proposed prefix. Those unused proposals become available on the following cycle. The weights do not imply six independent physical pools.

[Redirect selection](rtl/cpu17_redirect.sv) is per hart. A mispredicted branch retains its own result and cancels younger tokens. Load and value replay cancel the root too unless the private backend selects local repair. The earlier redirect wins. Trap and serial retirement flush remaining reservations for that context. Late arithmetic results still drain their reserved completion slots. Only a live, issued owner in that hart may receive a durable write. Tokens may not wrap across outstanding references.

## Service and progress

[Fetch admission](rtl/cpu17_fetch.sv) chooses the lower ROB occupancy on initial contention and uses round-robin for a tie. A continuously eligible loser takes the next turn. The private frontend, predictor, op cache, translation and retirement state never migrate between harts. Each hart has independent commit readiness.

The shared scalar cluster contains two ALUs, one MDU and one FP unit. The first preferred ALU differs by hart. Each port reserves a private return slot before accepting an instruction. Its record holds hart, epoch, token, PC and destination. Failed or squashed instructions keep the reservation until the backend consumes the return. A stalled consumer cannot retain the physical unit after deposit.

[The vector cluster](rtl/cpu17_lanes.sv) contains two integer lanes and one FP lane shared at beat granularity. Decode, mask, accumulator, old destination, VL, vtype, vstart and VRF contents remain local. Compute reserves both write banks conservatively. Loads to different banks may deposit together. Same-bank writes and compute contention use a round-robin grant. A losing context preserves the response, index, accumulator, flags and register bytes until accepted. Each local vector command still executes at the irrevocable head.

Service bounds require finite execution, response latency, downstream holds and release of credits. The shared issue and fetch schedulers limit a continuously eligible requester to one missed available opportunity. Admission of an entire multi-resource bundle also depends on all its budgets and private capacity. The tests do not establish unconditional progress for arbitrary programs.

## Memory, reset and domain policy

The [memory port](rtl/cpu17_memory.sv) allocates a separate slot for every accepted request. A single outgoing register feeds the selected provider. A credit covers the held request, external transaction and pending response until local consumption. The owner contains a hart, 32-bit epoch, global 64-bit ticket and inner 16-bit ID. The provider must echo the entire owner and payload ID. It may reply on the transfer edge or later, in either hart order. Incorrect or duplicate identities drain as stale. Tickets never wrap. At exhaustion switch to a fresh epoch. The inner transport may recycle independently after draining.

A returned response cannot displace a stalled response. A rotating arbiter chooses among ready slots on each hart, and a separate round-robin arbiter merges home and external replies. External responders must assert valid independently of ready and hold the entire response until transfer. The external provider must return exactly the owner it received. Wrong-identity filtering protects against stale replies. An external provider that forges a different outstanding owner's full identity violates the interface contract.

### Home bank and probes

[The home bank](rtl/cpu17_home.sv) accepts one hart operation or one peer write per clock. Its RAM is the single writable copy. The operation takes effect at request acceptance. Reads and AMOs snapshot the old word into an eight-entry delayed response table. The bank samples `home_delay_i` on acceptance. A zero setting still includes the table and output register. Ready entries rotate past older delayed ones. With all response slots occupied the peer can still write, because a peer write has no return obligation.

The peer addresses one of 128 aligned words in the small window or 2,097,152 in system RAM with `peer_word_i` and supplies byte enables in `peer_mask_i`. Hold address, mask and data until `peer_valid_i && peer_ready_o`. Nonempty writes, successful SCs and AMOs broadcast an aligned address to both private caches and load queues on that same edge. Each snoop invalidates the matching 16-byte line, advances the local cache version and revokes matching speculative loads. A changed version also conservatively rejects outstanding fills to unrelated lines. Serialized scalar and vector accesses use the same home. Vector stores take effect per element.

LR reserves the exact address and width. A write to any byte in the same 16-byte granule cancels both matching reservations. SC also consumes the issuing hart's reservation on failure. A private clear event or tile reset drops the corresponding reservation. Word AMOs update just the addressed half. Doubleword AMOs update the entire word. The integration tests exercise AMOADD, AMOSWAP, LR, SC and a release/acquire message through this bank. They check a finite set of allowed outcomes and do not establish general RVWMO compliance or a directory protocol.

Cold reset is synchronous and samples SMT enable and the initial epoch. Both domain IDs start at zero. Reset cancels internal ownership, and a new epoch must remain distinct from generations with late external responses. An independent hart reset is unsupported.

A management request is sampled on valid and ready. It must advance the epoch and, if SMT is requested, install identical domain IDs. A rejected request pulses reject and leaves the current contexts running. On acceptance the controller blocks new dispatch, drains old transactions under their original domains, waits for both private quiescence reports and empty shared credits, and resets the tile for one edge. The completion pulse marks installation of the new epoch, domains and mode. **Both architectural contexts restart from reset.** The caller must save any state it wants to retain. The inactive hart remains in reset. Domains are a scheduling policy and the external provider associates requests with the active epoch. Neither reset nor switching reverses external side effects. The provider must honor completion and ordering before reassigning memory.

### Runahead

Private value prediction and speculative load ordering are selected by `SPECULATE`. Runahead is a separate cold option. A translated aligned M-mode LD must be at the ROB head with an outstanding physical demand. The default threshold is 24 clocks. The controller captures each hart's architectural image, suspends retirement and explores using a reserved instruction fetch slot and two data prefetch slots alongside the trigger. Exploration can only issue reads and never commits stores. A return, stop or cancellation leads to drainage and restoration before normal execution resumes. Cache version checks also apply to speculative fills. The tests use bare addressing and no PMP restrictions for this path.

Predictors train privately and their contents are scrubbed on a successful switch. The simulations check functional separation. No timing-channel guarantee, physical implementation result or ISA certification is implied.
