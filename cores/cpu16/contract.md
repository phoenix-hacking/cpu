# CPU16 execution contract

CPU16 implements a selected integer and floating-point subset of the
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
| FP arithmetic | At SEW 32 or 64, `vfadd`, `vfsub`, `vfmul` in .vv and .vf forms, plus `vfrsub.vf`. |
| Fused FP | `vfmadd`, `vfnmadd`, `vfmsub`, `vfnmsub`, `vfmacc`, `vfnmacc`, `vfmsac`, `vfnmsac` in .vv and .vf forms. |
| Permutations | `vrgather.vv/vx/vi`, `vrgatherei16.vv`, `vslideup.vx/vi`, `vslidedown.vx/vi`, `vslide1up.vx`, `vslide1down.vx`, `vfslide1up.vf`, `vfslide1down.vf`, `vcompress.vm`. |
| Integer reductions | Same-width sum, AND, OR, XOR, unsigned and signed minimum and maximum. |
| FP reductions | Binary32 and binary64 `vfredosum.vs`, `vfredusum.vs`, `vfredmin.vs` and `vfredmax.vs`. |
| Data memory | Unit stride, constant stride, ordered and unordered indexed loads and stores, one through eight fields. EEW 8/16/32/64. Unit-stride fault-only-first loads include segmented forms. |
| State transfer | Packed mask loads and stores, whole-register loads with 8/16/32/64-bit elements and whole-register stores in groups of 1, 2, 4 or 8. |

Configuration selects min(AVL, VLMAX). Unsupported types set `vill` and clear
`vl`. A reserved keep-vl request traps. Ordinary illegal instructions preserve
state. Masked arithmetic cannot write v0. This integer profile also
rejects v0 as a masked data source. FP arithmetic can read v0 as data
while using it as the predicate. Whole-register transfers use their
own effective length even with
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

## Permutations and reductions

The 16-bit gather uses unsigned indices with EMUL equal to
LMUL × 16 / SEW. The decoder checks both register groups for alignment,
rejects an index group larger than eight registers and forbids overlap
between the destination and either source. Indices at or above VLMAX
read zero. A single-element slide inserts the scalar at element zero
for an upward slide or at `vl - 1` for a downward slide. Masking and
`vstart` apply to the inserted element too. Upward slides forbid
destination overlap with the data source. Downward slides permit it.
FP slides transfer the scalar bits subject to NaN boxing.

Reductions start with vs1[0], visit active elements in increasing
index order and write vd[0] once at the end. CPU16 chooses the same
deterministic order for both FP sum encodings. Each addition rounds at
the selected precision and contributes exceptions to the instruction.
The min/max operations choose a numeric operand over a NaN, canonicalize
two NaNs, flag signaling NaNs and order negative zero below positive
zero. With positive `vl` and an empty mask the raw seed is copied
without arithmetic. Zero length leaves the entire destination untouched.
Nonzero `vstart` traps on a reduction.

## Floating-point execution

The host requires both VS and FS enabled for vector FP. A standalone owner
supplies the current `frm` on the command and a 64-bit scalar FP register
in `rs1` for .vf. A malformed binary32 scalar box becomes a canonical
quiet NaN. Vector elements are raw IEEE encodings. Values 0 through 4
select RNE, RTZ, RDN, RUP and RMM. The profile traps on reserved `frm`
values even for a zero-length body.

One [shared FP unit](rtl/cpu16_fp_lane.sv) processes one element per
compute cycle, irrespective of integer lane count. It reads the old
destination before the write, forms a full 106-bit product, aligns it with
the addend, and rounds once. It preserves subnormals, canonicalizes NaN
results and checks tininess after precision rounding with an unbounded
exponent. The delivered format has a separate exponent limit. See
[the RISC-V F and V chapters](https://docs.riscv.org/reference/isa/_attachments/riscv-unprivileged.pdf)
and IEEE 754-2008 section 7.5.

Only active elements contribute to `completion_t.fflags`. The owner
receives the instruction's OR of NV, DZ, OF, UF and NX, held stable
through completion stalls. None of the current operations generates DZ.
The integrated host merges the flags into the existing FCSR on successful
retirement and marks FS dirty conservatively. A disabled context or illegal
encoding traps without an FP update.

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
illegal instruction. The single-hart peer and two-hart contention tests
use a shared memory model. Service order determines visibility and peer
writes drive the scalar snoop input. The [two-hart provider](tb/cpu16_pressure_tb.sv)
reserves one request slot and one response slot per hart. Its arbitration
and fairness assumptions apply only to this test environment.

## Reset and limits

Synchronous active-low reset clears the local register and sequencer state.
Successful stores survive in the external provider. A standalone owner must
cancel or drain outstanding writes, advance the epoch and prevent identity
reuse while older replies are possible. The integrated host uses its retained
external transport guard and drains for warm reset. The internal command link
resets together with its sole provider. The standalone reset suite
cancels unacknowledged writes. The integrated warm-reset suite instead
drains accepted vector instructions through retirement, resets local
state, then tests duplicate replies from the previous boot.

Excluded operations include vector FP divide, square root, conversions,
comparisons and widening reductions. Arithmetic widening or narrowing, speculative
chaining, read-port arbitration, vector request coalescing and Linux
qualification also remain open. The [verification plan](verification.md)
tracks the remaining obligations. The bounded contention runs do not
establish deadlock freedom for an arbitrary coherent system.
