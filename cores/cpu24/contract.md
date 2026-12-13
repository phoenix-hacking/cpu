# CPU24 implementation contract

## Machine and compatibility

The top is [cpu24_system](rtl/cpu24_system.sv). Parameters `T` and `BIG` select 4, 8, 16, 32 or 64 SMT2 tiles and a large-core prefix of length 0 through T. Default T is 64 and BIG is T/2. Hart h maps to tile floor(h/2), sibling h XOR 1 and NUMA node floor(2h/T). Four- and 64-tile machines were exercised. The driver supplies one synchronous clock, cold reset, time, interrupt levels, per-hart commit readiness, immutable instruction words and DRAM returns. Reset the system cold only when agents have stopped and external responses have drained.

Each profile uses a four-wide, eight-entry ROB configuration with the inherited RV64 scalar, floating-point, compressed, atomic, S/U and Sv39 facilities. The [capability ROM](rtl/cpu24_cap_rom.sv) reports the same software profile on both types, with VLEN 256, ELEN 64 and FLEN 64. Vector profile 1 identifies the inherited educational CPU16 subset. It does not certify the complete V extension. Physical vector lanes and decoded-operation cache geometry differ in [cpu21_smp_tile](rtl/cpu21_smp_tile.sv). A compact tile remains out of order. Its fetch credit `step_i` limits new opportunities while older work can progress.

[The cluster](rtl/cpu24_cluster.sv) retains CPU22's coherent physical span of 16 MiB starting at `0x80000000`, four homes, four dual-channel memory controllers, 16-byte lines, LR/SC reservations and live page relocation. A local directory can hold the dirty version. Directory installation orders writes and invalidates reservations. Relocation freezes dispatch, drains old requests, copies dirty data and updates placement after the translation barrier. Fabric placement generation and accelerator authorization generation are independent.

## Migration and retention

A trusted scheduler supplies a stable required profile, source and destination IDs, affinity decision, saved image and interrupt state. The mailbox accepts at `migrate_i && migrate_ready_o`. Present endpoints must be off. Reject an absent endpoint, a self-transfer, denied affinity, missing ISA or privilege or VM features, mismatched register widths or a different vector profile. The saved image contains x, f and v files, continuation PC, selected supervisor state, VL, VTYPE, VSTART, FCSR, VCSR, privilege and ASID. The scheduler owns architectural save and restore, translation invalidation and exclusion of other users of each endpoint. Hold both tiles asleep through acknowledgement.

While `restore_o` is high the image and target remain stable. Interrupt bits arriving through the restore handshake accumulate in `pending_o`. On `restored_i` the mailbox clears the saved image and pulses `transferred_o`. Sample pending bits with that pulse. The standalone firmware exercises real, cooperative cross-hart save and restore through coherent memory. The mailbox data path is tested separately. Automatic Linux process migration is outside this interface.

The [power controller](rtl/cpu24_power.sv) stops dispatch, drains outstanding work, saves, clamps and enters OFF. Resume passes through RESTORE and RELEASE. The drain covers the tile, its instruction response, shared traffic or management activity, and accelerator work including pending completions. Service completions and clear a paused command to allow progress. Interrupts cancel or reverse a sleep transition. The directory, scheduler and DMA control remain powered. These are synchronous retention and isolation controls. No clock synthesis, analog voltage change or state-destructive power removal is modeled.

## Offload protocol

The platform presents typed [command and mapping ports](rtl/cpu24_pkg.sv). The trusted runtime allocates physical pages, prevents unintended aliasing across contexts, provides unique live tags for each context and generation, orders CPU buffer accesses, and routes the level interrupt. It must keep inputs immutable and exclude conflicting writes until the result is observed.

| Boundary | Guarantee |
|---|---|
| Mapping | `map_valid_i && map_ready_o` programs one of four contexts. An aligned 16 KiB virtual window maps to a physical window with independent read and write bits per 4 KiB page. Generation starts at zero, increments on programming and saturates at 65,535. Cold initialization is needed to reuse the generation space. |
| Issue | A mapping change has priority over an unissued beat. A presented beat keeps its translation through the memory response and consumption. A remap waits, then the next access with a stale generation fails before issue. A command whose final access already finished can still succeed. Quiesce before reassigning buffers needed by a waiting consumer. |
| Queue | `submit_i && ready_o` transfers a descriptor. Two FIFO slots plus one active operation give three outstanding commands. Results are held in order. An active paused command retains its private state and occupies the engine. |
| Transfer | [cpu24_offload](rtl/cpu24_offload.sv) uses tile zero's coherent ingress with registered turn and response ownership. One DMA request can be outstanding. Each accepted request requires one later response with matching identity. An errored write must have no effect. A successful response implies coherent visibility. |
| Completion | Acknowledge with `complete_o && consume_i`. The level interrupt equals `complete_o && irq_enable_i`. Context, generation, tag, status, visible output count and fault address stay stable until consumption. Check status even when the visible count equals M × N. |

This aperture enforces the CPU22-based branch's permissions. CPU23 device translation, guest identity, interrupt injection and nested invalidation are pending integration. The ports are neither a guest register bank nor a standard matrix ISA.

## Arithmetic and recovery

The [matrix engine](rtl/cpu24_matrix.sv) computes row-major C = A × B, signed INT8 inputs and signed INT32 outputs. Only format 0 is accepted. M, N and K each range from 1 through 16. The maximum absolute dot product is bounded by 16 × 128 × 128 = 262,144. Arithmetic is exact with no rounding or saturation. Strides are bytes, at least K, N and 4N respectively. C and its stride must be word aligned. Checked 64-bit exclusive ends may equal 2³². The bounding range of C must be disjoint from both inputs, including stride gaps. A and B can overlap.

The default 2 × 2 tile uses four independent 16-byte operand banks, four signed accumulators, serialized byte fills and one outer product per MAC cycle. The 1 × 1 variant is the control. Refills never coincide with MAC reads. Edge slots suppress invalid transfers. Scratch and accumulators clear between tiles and before publishing completion. The counters track successful input bytes, successful output words and useful MACs, modulo 2³².

- A pause waits through a presented beat and retains all local progress. Deassert to resume. The engine cannot bypass the paused command.
- Abort cancels the active command, including a concurrent dequeue. It leaves queued successors intact. A descriptor merely being enqueued into an empty engine has no active owner yet.
- A logical reset stops admission, drains presented work, reports RESET for unfinished commands in order and pulses `reset_done_o` after reset deassertion and consumption. A terminal result already selected is preserved. An in-flight access fault takes precedence over cancellation of that beat.
- Bad descriptors perform no DMA. Protection and bus faults report the failing virtual address. No rollback occurs. The first `visible` successful words are ordered by tile row, tile column, then row and column within the tile, skipping masked slots. Reconstruct this prefix before retrying or discarding a partial output.
