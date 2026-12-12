# CPU16 execution contract

CPU16 implements a selected integer subset of the
[RISC-V V 1.0 specification](https://docs.riscv.org/reference/isa/unpriv/v-st-ext.html).
The standalone [execution unit](rtl/cpu16_core.sv) and the
[out-of-order host](rtl/scalar/cpu16_ooo.sv) use the same datapath.
The host leaves `misa.V` clear. Software for this teaching profile explicitly
enables VS and uses the instructions below.

## Supported instructions

| Class | Profile |
|---|---|
| Configuration | `vsetvl`, `vsetvli`, `vsetivli`. VLEN 128 or 256, ELEN 64. LMUL 1, 2, 4 and 8 support SEW 8 through 64. Fractional mf2, mf4 and mf8 support SEW up to 32, 16 and 8 respectively. |
| Vector CSRs | Register and immediate read/write, set and clear forms for `vstart`, `vxrm`, `vxsat` and their `vcsr` alias, plus read-only `vl`, `vtype`, `vlenb`. The rounding and saturation CSRs are storage only in this subset. |
| Integer lanes | `vadd`, `vand`, `vor`, `vxor` in .vv, .vx and .vi forms. `vsub`, `vminu`, `vmaxu` in .vv and .vx forms. |
| Permutations | `vrgather.vv/vx/vi`, `vslideup.vx/vi`, `vslidedown.vx/vi`, `vcompress.vm`. |
| Reductions | Same-width integer sum, AND, OR, XOR, unsigned and signed minimum and maximum. The initial value comes from vs1[0]. The destination is written once after the final element. |
| Data memory | Unit stride, constant stride, ordered and unordered indexed loads and stores, one through eight fields. EEW 8/16/32/64. Unit-stride fault-only-first loads include segmented forms. |
| State transfer | Packed mask loads and stores, whole-register loads with 8/16/32/64-bit elements and whole-register stores in groups of 1, 2, 4 or 8. |

Configuration selects min(AVL, VLMAX). Unsupported types set `vill` and clear
`vl`. A reserved keep-vl request traps. Ordinary illegal instructions preserve
state. Whole-register transfers use their own effective length even with
`vill` set. Packed mask transfers use ceil(vl/8) bytes. Successful vector
instructions clear `vstart`. CSR accesses preserve it unless explicitly written.

## Scheduling and register ownership

Only the oldest scalar instruction may issue a vector command. The
[scalar decoder](rtl/scalar/cpu08_decode.sv) marks it serializing, describes
the scalar operands, and checks that mstatus.VS is enabled. Scalar FP loads
and stores retain their separate width encodings and LSQ path.
The [service](rtl/scalar/cpu16_service.sv) binds the command to its ROB token.
Younger dispatch stops at the serializing boundary. The ROB consumes one
result with the scalar value or trap. Vector state may change before this
result handshakes, so the owner must be irrevocable.

A bank holds interleaved 64-bit words. The standalone build has 1, 2 or 4
arithmetic lanes and 1, 2 or 4 write banks. Each bank accepts one row per
cycle. Lanes writing different bytes in one row share the write. A second
row targeting an occupied bank defers that lane and all later lanes to
the next beat. Reads are combinational with unrestricted ports. Reductions
and compression process one source element per cycle. Masked, tail and
prestart data stay undisturbed, including when agnostic results are legal.

## Memory, faults and restart

[Memory decode](rtl/cpu16_memory_decode.sv) computes EMUL from encoded
EEW, SEW and LMUL. Indexed operations use the encoded width for offsets
and SEW for data. The implementation checks alignment, the eight-register
limit, register-file wrap and mixed-width overlap. Each fractional segment
field starts at a new register. Both indexed modes use ascending element
order. Fields within an element also execute in ascending order.

The execution unit permits one outstanding field. A request carries a byte
address, log2 byte size, right-justified data and the full epoch, tag,
element and field identity. Return that identity with the response on a
later cycle. A failed store must have no effect. Masked segments issue no
requests. A wrong identity drains with `stale_o` asserted and never advances
the live instruction. A response fault represents a synchronous memory
exception. Interrupt and debug events must use a separate path.

A regular fault reports the command PC, cause and failing field address.
`vstart` names the segment. Completed prior segments remain visible. The
implementation also retains successful fields of the faulting segment.
Retry with a fresh command tag starts at field zero of that segment, so
**a partial segment store can repeat previously successful fields in that
segment**. Use restartable, idempotent memory. A fault-only-first load
traps at index zero. A later fault instead sets `vl` to the segment index,
clears `vstart` and completes without a trap, even if index zero was masked.

The integrated host translates each naturally aligned field through the
shared MMU and PMP. Misalignment traps before a bus request. The service
steers bytes to and from the 64-bit physical bus. Vector traffic bypasses
the scalar data cache. A serializing retirement or trap invalidates local
cached state before resumed execution. The host marks VS dirty conservatively
on vector state changes, including partial memory faults. VS off raises an
illegal instruction. The host test uses one hart and a blocking provider.

## Reset and limits

Synchronous active-low reset clears the local register and sequencer state.
Successful stores survive in the external provider. A standalone owner must
cancel or drain outstanding writes, advance the epoch and prevent identity
reuse while older replies are possible. The integrated host uses its retained
external transport guard and drains for warm reset. The internal command link
resets together with its sole provider. Only the standalone suite currently
injects reset into active vector requests.

There is no vector FP, arithmetic widening or narrowing, speculative
chaining, read-port arbitration, vector request coalescing or Linux
qualification. The [verification plan](verification.md) tracks remaining
requirements including shared coherence, reset and replay stress.
