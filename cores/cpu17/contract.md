# CPU17 Wave 2 implementation contract

The measured profile has one physical core and two hardware threads. Each hart has four-wide dispatch and retirement, an eight-entry private ROB, independent register maps, privilege state and a 256-bit architectural vector register file. Hart IDs are 0 and 1. Both start at 0x80000000 in M mode. Instruction images are selected by hart and each hart owns its writable memory. This profile has no general coherent writable sharing or Linux SMP support.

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

A single external port admits one outstanding transaction per hart. A credit covers the held request, external transaction and pending response until local consumption. The owner contains a hart, 32-bit epoch, global 64-bit ticket and inner 16-bit ID. The provider must echo the entire owner and payload ID. It may reply on the transfer edge or later, in either hart order. Incorrect or duplicate identities drain as stale. Tickets never wrap. At exhaustion switch to a fresh epoch. The inner transport may recycle independently after draining.

Cold reset is synchronous and samples SMT enable and the initial epoch. Both domain IDs start at zero. Reset cancels internal ownership, and a new epoch must remain distinct from generations with late external responses. An independent hart reset is unsupported.

A management request is sampled on valid and ready. It must advance the epoch and, if SMT is requested, install identical domain IDs. A rejected request pulses reject and leaves the current contexts running. On acceptance the controller blocks new dispatch, drains old transactions under their original domains, waits for both private quiescence reports and empty shared credits, and resets the tile for one edge. The completion pulse marks installation of the new epoch, domains and mode. **Both architectural contexts restart from reset.** The caller must save any state it wants to retain. Disabling SMT holds hart 1 in reset. Domains are a scheduling policy and the external provider associates requests with the active epoch. Neither reset nor switching reverses external side effects. The provider must honor completion and ordering before reassigning memory.

Default programs use conservative memory ordering. The optional SPECULATE parameter enables the private value prediction controls and speculative load policy for the control bench. Runahead stays disabled. Predictors train privately and their contents are scrubbed on a successful switch. This is a functional isolation check. No timing-channel guarantee, physical implementation result or ISA certification is implied.
