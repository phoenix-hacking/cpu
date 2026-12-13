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

## Early Linux verification profile

The [kernel test](verification/kernel/README.md) runs a single hart,
VLEN 256, two vector lanes and either four or six scalar issue lanes
with eight ROB entries. It uses the normal serializing host service.
Machine firmware hands off to a Linux Image at physical 0x80200000.
The kernel enables Sv39 and calls an early test from `start_kernel`.

The guest explicitly invokes Linux's vector sizing and context helpers
on two test task structures. A local supervisor trap vector handles
STIP, breakpoint, VS-Off illegal access and a delegated yield ECALL.
Each event returns through SRET before the test invokes the vector
switch helper. The test consumes deferred restore in supervisor mode.
The device tree and `misa` leave V unadvertised because the CPU16
arithmetic profile is incomplete. The test stops before general hardware
discovery, normal task scheduling, process execution or signal delivery.

## Optional issue window

[CPU16 window](rtl/cpu16_window.sv) wraps the same CPU16 core. It accepts
one command or one dependent group at a time. Ordinary operations still
use the base command and memory ports. No change to the host ROB or its
serial issue policy is required to run the baseline. The window is an
alternative issue boundary for a caller that can supply prediction outcomes.

The added instructions require LMUL 1, `vstart=0` and unmasked execution.
Reserved group shapes and malformed chains return a single illegal
instruction completion for the parent. They preserve architectural state.

| Issue form | Accepted group |
|---|---|
| Single widening | `vwaddu.vv`, `vwadd.vv`, `vwsubu.vv`, `vwsub.vv` from SEW 8, 16 or 32 to twice that width. An even destination starts an EMUL 2 group. Narrow sources may alias the upper register only. Empty bodies succeed. |
| Vector chain | A nonempty SEW 32 `vfadd.vv` feeds `vfadd.vf` through the element bypass. Both use the existing FP lane with separate rounding modes and flag accumulators. |
| Scalar chain | The same producer feeds `vmv.x.s`, then a dependent RV64 `addi` through the [host integer datapath](rtl/scalar/rv64_execute.sv). Both scalar destinations must be nonzero. |

The caller supplies the entire group at command acceptance. Each descendant
must identify its immediate source, use the same epoch and have a unique
tag. The scalar path takes element zero as soon as it executes. Later
producer elements can still be canceled. The vector path forwards each
element before the producer starts its next beat.

The [private vector file](rtl/cpu16_versions.sv) uses four slots, one
32-bit read and one 32-bit write port per bank. The two operand slots are
filled through internal unit stores from the committed core. The other
two slots hold low and high SEW-sized halves, or parent and child results.
The bank is the starting register number plus the element index modulo
the bank count. The row is unique to the slot and element quotient.
Oldest element wins a contested bank, with the lower slot winning ties.
Unserved requests retain ownership until granted. Eventual progress
requires ready ports, eventual resolution and a draining completion sink.

For a chain, the resolution identity is the parent epoch and tag.
A valid resolution is sampled only with `resolve_ready_o`. Kind 0 approves
the finished group. Kinds 1, 2 and 3 cancel for a branch redirect, value
misprediction or memory replay. The caller supplies these events and
withdraws stale tokens. It must avoid reusing a live identity. Cancellation
takes priority over execution, revokes all descendants and discards any
in-flight source export. No cancellation is accepted after approval.
On approval, internal loads install the versions in program order and
completions report scalar results and flags in that order. No other
command can observe a partial group. Internal transfers are isolated
from external memory and stale replies. Reset clears committed state
and revokes all private ownership. Unowned physical rows need no clearing.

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
comparisons, narrowing and widening reductions. The optional window
limits read ports on its private versions. General host-side speculative
issue, vector request coalescing and general Linux qualification remain open. The [verification plan](verification.md)
tracks the remaining obligations. The bounded contention runs do not
establish deadlock freedom for an arbitrary coherent system.
