# CPU16 vector execution contract

This first implementation is a standalone RV64 vector execution unit with a
scalar command interface. It cannot yet fetch scalar programs or advertise V
to an operating system. The encoding reference is the
[ratified V 1.0 chapter](https://docs.riscv.org/reference/isa/v20260120/unpriv/v-st-ext.html).

## Supported instructions

| Class | Profile |
|---|---|
| Configuration | `vsetvl`, `vsetvli`, `vsetivli`. VLEN 128 or 256, SEW 8/16/32/64, LMUL 1/2/4/8. Both mask and tail policy bits are retained. |
| Integer | `vadd`, `vand`, `vor`, `vxor` with .vv, .vx or .vi operands. `vsub`, `vminu`, `vmaxu` with .vv or .vx. |
| Cross-lane | `vrgather.vv/vx/vi`, `vslideup.vx/vi`, `vslidedown.vx/vi`, `vredsum.vs`. The reduction walks one element per cycle and writes only at the end. |
| Integer memory | Single-field unit stride, constant stride and ordered or unordered indexed loads and stores. Data and index EEW must equal SEW. Both index modes are serviced in element order. |

The core selects the smaller of AVL and VLMAX. An unrepresentable type writes
`vill` and clears `vl`. A reserved keep-vl request traps. Illegal operations
preserve configuration and restart position. Group alignment, overlap, masked
writes to v0, reduction restart and reserved encodings are checked before any
write. Inactive and tail elements remain undisturbed even when agnostic
results would be permitted. The register file uses disjoint byte enables.
There are 1, 2 or 4 arithmetic lanes and one outstanding memory element.

## Connect a scalar owner

1. Present the instruction, PC, scalar values including x0 as zero, reset epoch
   and ROB tag. Keep the packet stable until `cmd_valid_i && cmd_ready_o`.
   Only issue an irrevocable, oldest command. Partial state can change before
   completion. Privilege checks, vector enable and ordering against older
   scalar memory operations belong to the issuing side.
2. Accept a byte-addressed request on the valid/ready edge. Size is log2 bytes,
   and the integer payload is right-justified. Each response echoes the entire
   epoch, tag and element. Return one response starting no earlier than the
   following cycle. The provider checks alignment, translates addresses and
   reports access or page faults. A failed store has no effect.
3. Hold younger retirement until the completion handshake. A successful
   configuration returns its length for scalar writeback when rd is nonzero.
   A memory trap returns the issuing PC, supplied cause, element address and
   `vstart`. After repair, issue the same instruction with a fresh tag.
   Earlier stores remain visible and completed load elements keep their data.
   The unit clears `vstart` on success. Masked elements issue no request.
4. Synchronous active-low reset cancels local ownership and clears the vector
   state. Previously successful stores remain visible. Require the provider
   to cancel or drain any outstanding store before allowing conflicting new
   traffic. Advance the external epoch on reset. Never reuse a tuple while
   its old response can arrive. Mismatched responses are consumed and
   reported by `stale_o` without completing or writing an element.

There is no zero-latency memory bypass, speculative kill, register renaming,
context port, vector FP, segmented or fault-only-first operation. Chaining,
bank arbitration, scalar integration and OS support remain future work.
