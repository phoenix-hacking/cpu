# CPU15 runahead explorer and memory adapter

These sources are additive to the qualified CPU15 value-prediction core and
standalone runahead components. Their integrated qualification belongs to the
wave-three campaign. The explorer is a small sequential engine that decodes
actual returned instruction bytes; it is not the normal out-of-order backend.
The enclosing CPU supplies the committed checkpoint, enters runahead, blocks
architectural retirement and stores, restores the checkpoint, and retries the
original head load.

## Explorer interface and instruction semantics

`cpu15_runahead_engine` captures all 32 integer registers, the trigger PC,
trigger destination, and complete 280-bit parent owner on `start_i`. It loads
one register into its operand map per edge for 32 edges before asserting
`initialized_o`. Integer zero is seeded as zero and never written. The unresolved
trigger destination is poisoned. Later changes to the incoming snapshot cannot
change the captured image. The wrapper accepts checkpoint acknowledgement only
after initialization and supplies effective exploration permission on `active_i`.

Each instruction is fetched by a real aligned eight-byte memory read. The
current PC selects the lower or upper 32 bits of the returned word. The engine
supports these 32-bit RV64 instructions:

| Class | Instructions |
|---|---|
| Arithmetic | ADD, ADDI, XOR, XORI |
| Immediate construction | LUI, AUIPC |
| Control flow | BEQ, BNE, JAL |
| Integer loads | LB, LBU, LH, LHU, LW, LWU, LD |
| Temporary integer stores | SB, SH, SW, SD |

Compressed, floating-point, atomic, CSR, fence and other unsupported encodings
stop exploration without pseudo-retiring that instruction. The architectural
retry handles them normally. Fetch faults, a misaligned or out-of-range fetch
PC, and the finite pseudo-instruction budget also stop exploration. The supported
read region is `0x0000000080000000` through `0x00000000ffffffff`; the wrapper
additionally requires the declared bare machine-mode permissions and domain.

The additive `cpu15_runahead_operand_map` preserves the earlier poison-map
semantics while exposing the actual stored source values and source-poison flags
to independent checkers. ADD, XOR, branch equality and address generation use
that production datapath. Both used operands propagate poison, including XOR of
a poisoned operand with itself. A poisoned result has value zero plus asserted
poison; zero alone is not a known value. A poisoned branch follows the explicitly
chosen fall-through exploratory path and reports `branch_suppressed`. It does
not claim a valid branch decision. Known BEQ/BNE and JAL update the exploratory
PC according to their decoded immediates.

Pseudo-retirement requires the separate `pseudo_valid_o && pseudo_ready_i`
handshake. `pseudo_o.valid` reports that accepted pre-edge event. Its full parent
owner and fetch sequence bind the instruction to the actual instruction-read
transaction. It exposes the PC, original instruction, next PC, actual operand
values and poison, destination, byte masks and temporary-memory actions.
Unused source values have no semantic meaning; an immediate appears as source 1
when that register source is unused. A poisoned raw register value must always
be interpreted with its poison flag.

## Temporary memory and read-only prefetches

The unchanged byte-valid temporary store is instantiated with eight-byte words.
Known-address stores only update this structure. Poisoned store data marks each
written byte unknown, replacing any previous known byte. There is no memory-write
output from the explorer. Every byte of an access must lie in the admitted RAM
region, including accesses crossing an eight-byte word.

A load is known only when every requested byte is forwarded and known. Signed
and unsigned extension then follow the decoded load instruction. An invalid
address, poisoned byte or partial forwarding poisons the destination and causes
no external data request. A complete miss may issue an aligned read-only
prefetch if the address is known and no temporary eviction has occurred during
the epoch. The destination is poisoned even when that prefetch later returns:
returned prefetch data never supplies an explorer operand or architectural
completion. This is a prefetch hint, not fallback data for a load.

After any temporary eviction, all further nonfullyforwarded data loads remain
poisoned without issuing prefetches. This conservative epoch-wide restriction
prevents loss of store-alias history from authorizing a memory fallback.
Completely known forwarding remains valid after an unrelated eviction. It is a
scope and performance restriction, not a general memory-disambiguation scheme.

## Ownership and cancellation

Every engine request carries the parent owner and a 64-bit sequence beginning
at one. The sequence covers both instruction reads and data prefetches. The
wrapper combines them into a 344-bit request owner. Complete parent ownership
must remain unique while an old response can recur; sequence exhaustion is
asserted rather than silently wrapped. Architectural lifetime and epoch-wrap
proofs remain separate obligations.

The local engine offer can be canceled before adapter acceptance when effective
exploration permission falls. Once the adapter accepts it, the adapter owns an
immutable stored obligation. A stalled physical request remains stable through
cancellation and is still sent and drained. Instruction responses compare the
full parent and sequence. A matching outstanding response may drain after
exploration stops, but it cannot execute an instruction or pseudo-retire then.
The wrapper drains every accepted instruction read and prefetch before clearing
the engine or restoring the epoch. `clear_i` asserts that no accepted instruction
fetch is abandoned.

## Reserved physical adapter

`cpu15_runahead_adapter` instantiates the unchanged full-owner credit ledger.
Slot zero is reserved for the original core service, slot one for exploratory
instruction fetch, and the remaining one to four slots for data prefetches.
The currently qualified integrated profiles define their exact slot counts.
Exploration cannot consume the core or instruction-fetch reservations.

Admission captures the complete owner, request and coherence version into the
corresponding physical queue entry. A registered selection holds the next
physical request stable until acceptance. Core and instruction-fetch traffic
use round-robin preference when both await transmission; data prefetches follow
those critical classes. Capacity reservation alone is not a proof of physical
memory fairness or a bound on an already stalled request.

The original core receives its original request ID on return. Its full adapter
owner uses a separate fixed domain (`0xffff`), the current warm-reset epoch, and
a monotonic serial; engine parents use domain zero. The transport guard must
supply its own nonreused external IDs and translate responses back to the queue
slot. A response for the current physical send is supported on the same edge as
acceptance, as are ordinary delayed and backpressured responses. Queue counts,
response classes and accepted ownership are asserted against the actual credit
ledger, rather than independent capacity counters substituting for that ledger.

Cancellation marks accepted engine requests killed and retains their capacity
until their responses drain. The core service remains live. Only an accepted,
nonerror, unkilled data-prefetch response may offer a cache fill; the original
captured coherence version accompanies that offer. The enclosing cache must
independently accept or reject that version. A fill is not an architectural load
completion. Instruction-fetch responses never become data-prefetch fills.

Cold reset covers the complete external response domain. Architectural warm
reset must drain the adapter and transport before clearing their storage. The
adapter itself does not turn an uncoordinated reset into a cancellation protocol.
