# CPU16 measured results

Wave 3 is underway alongside the remaining Wave 2 integration work.
The record uses `wave` for the last completed milestone and `active_wave`
for current work. All twelve stage scenarios have source-bound
checks for the [implemented profile](contract.md). The cumulative
graduation gate remains open in the
[requirements register](verification/requirements.json).

| Requirement | Checked evidence | Scope |
|---|---|---|
| V001 | [Configuration](verification/configuration-results.json) | 128 type groups with 12 AVL checks each |
| V002 | [Masks and aliasing](verification/masks/results.json) | 48,384 cases at each VLEN |
| V003 | [Bank contention and widening](verification/window/results.json) | Nine fixed-VLEN configurations, 4,320 trials and 864 dependent kernels |
| V004 | [Translated restart](verification/programs/restart.json) | 256 traps and retries plus 32 masked-out fault controls |
| V005 | [Memory and peer traffic](verification/memory/traffic.json) | 26,880 standalone cases and 73 programs on each host width |
| V006 | [Vector FP](verification/fp/results.json) | 11,378 operations per run, four runs |
| V007 | [Integer](verification/permute/results.json) and [extended permutation and reduction tests](verification/reductions/results.json) | 24,192 + 31,200 trials per VLEN, two UVM runs and eight stencil runs |
| V008 | [Speculative chains](verification/window/results.json) | 324 scheduled squashes and 360 approved chains with ordered completion |
| V009 | [Kernel-only Linux](verification/kernel/results.json) | 36 switch cases on two cold boots, 9,216 register words and 49,152 vector byte transfers |
| V010 | [Reset](verification/reset/results.json) | 24 standalone cases and eight host warm resets |
| V011 | [Shared-port contention](verification/memory/pressure.json) | 12 two-hart runs with all eight arbitration combinations per seed |
| V012 | [Checker sensitivity](verification/standalone-results.json) | Twelve targeted mutations and trace comparisons |

## Executable workloads

The [program bench](tb/cpu16_workloads_tb.sv) boots each kernel independently.
Each of the seven programs runs at lengths 1, 8 and 19, with seeds 1 and
42 on four- and six-wide hosts. All 84 [runs](verification/programs/workloads.json)
check retirement order, branch iterations, store addresses, byte enables,
data and the complete 128-word output area including untouched words.
The input arrays and independent expected outputs are generated in SV.
The programs execute on the RTL host with VLEN 256 and two lanes.
At SEW 32 and LMUL 1 the long loop consumes 8, 8 and 3 elements.

| Program | What it exercises | Independent result |
|---|---|---|
| SAXPY | Scalar FLW, vector loads, `vfmacc.vf` and vector store | Binary32 encoding of the exact small integer `2*x+y`, with no FP flags |
| Interleaved pairs | Two-field segment load and store | Sum and difference modulo 2³², interleaved in memory |
| Gather and scatter | Unordered indexed gather and ordered indexed scatter to four colliding slots | Each transformed word in issue order, including overwritten values |
| Vector checksum | `vredsum.vs` with the prior result as the next seed | Sum modulo 2³² with initial value 9 |
| Stream filter | Mask load and `vcompress.vm`, with a supplied count for each input block | Stable packing including an empty middle block, no output for inactive elements |
| Reverse and bias | Negative and zero byte strides in one loop | Source in reverse order minus 125, modulo 2³² |
| Scalar checksum | RV64 load, add, branch and word store | Same input, initial value and result as the vector checksum |

### Checksum cost

The experiment asks when the reduction saves enough loop work to repay
vector setup. These are total simulated cycles from cold release through
the final WFI, including setup, instruction fetch, memory and seeded
stalls. For each seed the two host widths produced the same counts.
Both programs use the [same blocking provider](tb/cpu16_program.svh)
and conservative memory policy. The scalar code uses the scalar cache
path, while vector accesses use the serial element path.

| Elements | Scalar records | Vector records | Scalar cycles, seeds 1 / 42 | Vector cycles, seeds 1 / 42 |
|---:|---:|---:|---:|---:|
| 1 | 15 | 20 | 227 / 255 | 493 / 499 |
| 8 | 50 | 20 | 596 / 619 | 581 / 577 |
| 19 | 105 | 34 | 1,173 / 1,193 | 1,080 / 1,085 |

At length one the scalar program finishes first. At length 19, vector
execution saves 93 and 108 cycles. The reduction in retired instructions
is much larger than the time saved. These short programs measure a
particular implementation and provider. A throughput study would need
longer streams, a broader sample of stalls and controlled memory traffic.

### Three-point stencil

The [stencil program](tb/cpu16_stencil_tb.sv) stores input in reversed
blocks. It uses 16-bit gather indices to restore logical order. Upward
and downward slides bring in the samples just outside each block.
The program alternates integer and FP scalar registers as sources for
these boundary values. The central sample and its two neighbors are
added with zero padding at the ends of the 19-sample stream.

Each block carries the two sums, minimum and maximum into the next
block in four vector registers. Both precisions end with three active
elements. Every run checks all 19 output stores and four summary stores
against integer arithmetic on the original samples, as well as byte
enables, guard words and retirement order. Three more reductions produce
an inexact addition, a masked signaling NaN and an active signaling NaN.
The scalar CSR read must see both NX and NV, giving `fflags = 0x11`.

| Precision | Blocks | Retired instructions | Reductions including flag tests | Seed 1 cycles | Seed 42 cycles |
|---|---:|---:|---:|---:|---:|
| Binary32 | 3 | 89 | 15 | 2,920 | 2,964 |
| Binary64 | 5 | 125 | 23 | 3,755 | 3,792 |

The four- and six-wide hosts produced matching digests and cycle counts
for each seed. These are eight additional [workload runs](verification/reductions/results.json)
at VLEN 256 with two lanes. The program emits a fixed number of blocks
for each precision. The earlier checksum programs exercise runtime
strip mining.

## Supervisor context switching

The [scheduler test](tb/cpu16_context_tb.sv) alternates two supervisor
execution streams on one hart. Machine mode sets up PMP, enables the
timer interrupt and enters each stream with MRET. The streams have
different data in all 32 registers, different rounding and saturation
bits, and different active and restart lengths.

| Context | Configuration | vl | vstart | vcsr |
|---|---|---:|---:|---:|
| A | e32, m1 | 6 | 3 | 5 |
| B | e16, m1 | 13 | 5 | 2 |

Every visit checks the restored VS field, explicitly enables vector
access, reads the vector CSRs and increments v8 starting at the restored
index. The test checks that the increment clears `vstart`. Software puts
the nonzero index back before switching. Each visit changes the expected
register image, so a stale restore disagrees with the next save.

At the switch, the handler records the outgoing status and four vector
CSRs. It clears `vstart`, uses four e64,m8 stores for the full register
file and restores the next owner with whole-register loads followed by
`vsetvl` and CSR writes. A separate model checks every store against
the correct owner's state. A wrong owner, stale word or incorrect restart
position fails even if a later visit overwrites the slot.

Each [run](verification/programs/context.json) has nine entries into
supervisor mode, nine saves and 54 supervisor state checks. The final
save ends the run. The two hosts start with opposite owners. Together
they cross both owners with Clean, Dirty and Off at each of three events.

| Event | Expected trap |
|---|---|
| Timer after WFI | Machine timer interrupt with the following PC saved |
| Synchronous exception | Breakpoint when enabled, illegal vector CSR read when VS is Off |
| Voluntary yield | Supervisor ECALL |

The test explicitly sets VS before each event. The scheduler uses fixed
resume addresses and saves vector state eagerly. The separate Linux
test below checks conditional saves and deferred restore.

## Early Linux vector switches

Both [CPU16 hosts](tb/cpu16_kernel_tb.sv) cold-booted the same Linux
6.12.60 Image, cleared BSS, built page tables, enabled Sv39 and retired
`start_kernel` at its linked address. The [built-in workload](verification/kernel/cpu16_probe.c)
runs immediately after the initial stack guard is set. Linux's
`riscv_v_setup_vsize` measured a 1,024-byte register file. The result
is limited to this kernel-only profile.

| Host width | Cycle at start_kernel | Cycle at stop | S-mode retirements | U-mode retirements |
|---|---:|---:|---:|---:|
| 4 | 499,351 | 749,212 | 50,998 | 0 |
| 6 | 499,377 | 749,238 | 50,998 | 0 |

The two test tasks use the distinct vector profiles in the supervisor
test above. The guest alternates the owners across Dirty, Clean and Off
states. For each state, both owners take a supervisor timer interrupt
after WFI, a synchronous exception and a voluntary ECALL. The exception
is a breakpoint when enabled and a denied `vstart` read when Off.
Each event must reach the linked handler, preserve its trap frame and
return to the exact resume PC. The guest then passes the captured
status to Linux's unmodified `__switch_to_vector`. On reentry it checks
the deferred flag, exercises the Off no-op where applicable, and
explicitly reactivates the owner before `riscv_v_vstate_restore`.

For each host, six Dirty visits increment v8 with `vadd.vi` starting
at the restored nonzero index. Each update must clear `vstart` before
the guest reinstates it. Linux executes 72 `vle8.v` and 24 `vse8.v`
instructions across eighteen restores and six Dirty saves. Twelve
Clean or Off switches must produce no vector stores.

The independent [SV checker](tb/cpu16_kernel_check.sv) checks both
the restored and outgoing register file, every vector transfer address
and saved byte, all control fields and trap order. It samples the native
cross only after a complete visit. Each host hits all 18 combinations
of task profile, VS state and event. The hosts produce identical event
traces. Two additional boots independently alter the immediate in the
add and the register group saved by the first store. The guest still
reaches the stop point in each case. The checker rejects word 33 of
the first outgoing image and byte zero of the first save, respectively.

The [archive](verification/kernel/results.json) includes one losslessly
compressed copy of the matching traces, kernel and tool identities,
both sets of native bins and the two first failures. The
[reproduction guide](verification/kernel/README.md) separates trace
replay from rebuilding the guest. General Linux scheduling, automatic
vector discovery, userspace and signals remain outside this test.

## Translated fault and restart sweep

Each [program](tb/cpu16_restart_tb.sv) issues an eight-word load or store
across an Sv39 boundary. MPRV selects user permissions for the data. The
faulting position ranges from zero to seven. At index zero the vector
begins on the denied page and crosses halfway through. Otherwise the
first word on the second page is the target. Masked trials use the
alternating pattern that keeps the target active.

| Injection | Load / store cause | Observable distinction |
|---|---|---|
| Invalid leaf PTE | 13 / 15 | Page walk finds no mapping |
| Valid leaf with U cleared | 13 / 15 | Translation denies user access |
| PMP TOR denying the physical page | 5 / 7 | The bad element never reaches the provider |
| Bus error on the target word | 5 / 7 | The provider sees one rejected transfer with no write effect |

The checker requires the exact retirement PC, cause, fault address and
active prefix. The machine handler reads `vstart`, `mepc`, `mcause`
and `mtval`. It saves the partial register to an independent page before
repairing the leaf and PMP settings, fencing and returning to the same
instruction. The checker compares the partial register and memory,
then verifies that each active element succeeds exactly once in order
and that `vstart` clears before the next vector instruction.

Each [host record](verification/programs/restart.json) includes
128 faulting trials and 16 controls that invert the mask to suppress
the potential bus fault. Each width completed 832 successful data
transfers at the tested addresses. Setup and snapshot traffic is
excluded from that count. V004 covers these aligned e32 unit-stride
operations. Segmented replay, coherence and multiple outstanding
requests are outside this sweep.

## Vector memory and snoop replay

The [standalone bench](tb/cpu16_memory_cross_tb.sv) issues commands to
the four-lane, one-write-bank core at VLEN 256, LMUL 1 and length four.
A byte model derives the ordered element and field list before issuing
each command. It checks tag, epoch, element, field, address, width,
payload and completion. Each trial compares a 512-byte memory image and
reads back all four elements of every data register through vector stores.
The implementation chooses element order even for unordered operations.
The test checks that implementation choice.

The [400 standalone bitmaps](verification/memory/traffic.json) cover
8-, 16-, 32- and 64-bit elements with one through eight fields.
Unit stride, positive and negative gaps, zero stride and both indexed
orders include disjoint or repeated addresses where applicable. Partial
overlap requires two or more fields. Index widths vary independently.
Seed 42 controls request and completion stalls, peer byte selection
and stale replies with an incorrect field.

| Group | Required bits per group | Trials |
|---|---|---:|
| 368 ordinary groups | Three placements × four masks × two peer locations × load/store | 17,664 |
| 32 fault-only-first groups | Two boundary placements × four masks × two peer locations × four fault positions × field count | 9,216 |

Placements include a page interior, a 64-byte boundary and a 4 KiB
boundary. The masks are unmasked, 0xb, 0xe and zero. Suppression, early
termination or repeated addresses can prevent a crossing. Of the 26,880
cases, 13,696 touched multiple 64-byte regions, 5,696 touched multiple
pages and 6,720 repeated an address. These counts overlap. Of 283,392
target transfers, 141,696 had a peer byte write in the requested field.
Fault-only-first cases produced 1,152 traps at element zero, 4,608
reductions of `vl` and 3,456 masked fault targets.

The [peer bench](tb/cpu16_peer_tb.sv) boots the four- and six-wide hosts
independently with two lanes, VLEN 256, Sv39 and PMP. Each host runs 70
e32 load/store pairs plus three delayed scalar replay trials at seed 42.
The address model maps adjacent virtual pages to disjoint physical pages.
One-field zero stride cannot span the boundary and runs at one placement.
The peer wins a slot before each target access and each page-table read.
It writes and snoops a fresh word before loads and samples both halves of
the containing doubleword around stores. Scalar loads check the two sides
of the boundary and an unmasked dump includes inactive elements. Each
width produced 409 target loads, 409 target stores and 1,419 PTE reads.

In each delayed trial the provider samples the old scalar payload,
then the peer overwrites the word and snoops it before the delayed
response. Delays of 8, 16 and 32 cycles each require one replay, two
physical reads and the new value at retirement and at its dependent add.
The three-entry LSQ, single translation slot and single MSHR must each
reach capacity and subsequently drain.

## Two-hart contention

The [shared-port bench](tb/cpu16_pressure_tb.sv) executes two four-wide
CPU16 hosts with VLEN 256 and two lanes. Hart 0 verifies 96 scalar loads.
Hart 1 runs four rounds of an eight-element e32 load across noncontiguous
pages, adds the round number and stores the result. It fences and publishes
a flag. Hart 0 polls, fences and checks all four result doublewords.
The provider sends each store snoop to the other hart. An independent
Sv39 walker repeatedly fetches three PTEs and a DMA writer issues snoops
to both harts on a disjoint address.

The provider reserves a request and a reply slot per hart and grants one
of four clients every P cycles in round-robin order. The bench checks
all 128 combinations of request mask, cursor and hart order for a legal
winner and decreasing distance to service. A persistent request must
win within 4P cycles. Each admitted hart request must return within
4P + 12 cycles. The bench also bounds retirement gaps at 2,048 cycles,
limits runs to 40,000 cycles and requires the queues and replies to drain.

Each row below summarizes four [runs](verification/memory/pressure.json)
using seeds 1 and 42 with both hart orders. An overlap cycle requires
hart 0's LSQ and MSHR to be full while hart 1 offers vector data and
both external clients request service.

| P in cycles | Completion cycles | Overlap cycles per run | Longest wait in cycles | Largest retirement gap in cycles |
|---:|---:|---:|---:|---:|
| 1 | 1,947–1,985 | 43–55 | 4 | 162 |
| 2 | 2,171–2,183 | 123–149 | 8 | 193 |
| 3 | 2,283–2,319 | 177–206 | 12 | 206 |

An arbitration hit requires an actual grant to the walker or DMA writer
while a scalar or vector demand waits. The request slot is empty for
a new arrival and full for a queued demand. All eight combinations must
occur for each seed across its six runs. The walker won against a queued
vector demand only once per seed, with the harts swapped and P = 2.
These are bounded progress witnesses for this provider. Whole-system
deadlock freedom with arbitrary fabric stalls remains unproved.

The [runner](verification/memory/run.py) requires the expected first fatal
for each of ten controls. They change a response tag, a stored byte,
a fault-only-first reply, a scalar snoop, a physical store, a vector
read or a published result, or deny service to the walker, DMA writer
or vector-producing hart. The [archive tests](verification/memory/test_archive.py)
exercise missing cells, incorrect measurements and stale evidence.

## Integrated program

The [SystemVerilog program and checker](tb/cpu16_ooo_tb.sv) observe
retirement and physical memory traffic. All four runs used VLEN 256, two
lanes, two write banks and the conservative memory policy. The bus and
retirement ports had seeded stalls. Each combination of width 4 or 6 and
seed 1 or 42 produced 76 retirement records including four traps.

| Event | Observed result |
|---|---|
| Configuration with VS disabled | Illegal instruction, followed by trap-handler recovery and explicit enable |
| Eight halfwords crossing an Sv39 page | The missing second page faults at virtual address 0x1000 with vstart 3. The handler installs a leaf, fences and retries. Each physical element was read once. |
| Scalar-dependent vector addition | Adding x6 to v8 gives the sequence 11 through 18 in v9. |
| One rejected vector store | Access fault at 0x1044 with vstart 2. Nine attempts produced exactly eight successful halfword writes. |
| Scalar observation | A scalar load before the store reads the old value. Two scalar loads after restart read the updated bytes. The program checks vlenb, vtype, vl, vstart, vcsr aliases, VS dirty and SD. |
| FP enable and rounding | With VS on and FS off, `vfadd.vf` traps. After recovery, a scalar FLW supplies a half-ulp operand. RUP rounds the first element up to 0x3f800001 and the second signaling NaN becomes 0x7fc00000. A scalar load verifies both results. |
| Accrued flags | The vector result carries NV and NX. A prior DZ survives, FCSR reads 0x79 and FS becomes dirty. Clearing flags before `vfmacc.vv` yields a new 0x11. |

This is one directed machine-mode program using MPRV for user-address
translation. It exercises the real ROB, MMU, PMP and scalar service. The
provider is single-hart and blocking. Separate [peer tests](#vector-memory-and-snoop-replay)
exercise concurrent traffic. Speculative issue from the full scalar host, the complete V
instruction set and normal Linux process scheduling remain unqualified.

## Integer reductions and permutations

The [permutation bench](tb/cpu16_permute_tb.sv) fixes VLMAX at eight
by varying LMUL. It checks the eight integer reductions, all three
`vrgather` forms, immediate and scalar forms of both slides, and
`vcompress.vm`. It compares the entire destination in order, including
undisturbed elements. For reductions a separate scalar fold starts
from vs1[0], including when all source elements are masked out.

At each SEW, the test tries disjoint registers and overlapping
destinations. Legal cases include in-place slide-down and reductions
aliasing either input. Reserved overlaps for gather, compression and
slide-up must trap with the original instruction in the trap value and
leave the destination intact. These are checks of the local profile.

Each of 168 groups covers nine lengths, four mask patterns and four
data or offset variants. The latter include cross-lane offsets, reads
above vl but below VLMAX, out-of-range indices and a scalar offset
with its top bit set. At each geometry 19,584 legal operations and
4,608 illegal controls passed. The [record](verification/permute/results.json)
requires every bitmap bit and matching readback digests for one lane
at VLEN 128 and four lanes at VLEN 256.

## Floating-point reductions and permutations

The [second V007 bench](tb/cpu16_reductions_tb.sv) checks all four
same-width FP reductions, integer and FP single-element slides in both
directions and the 16-bit-index gather. The [record](verification/reductions/results.json)
requires identical full-destination readbacks and flag digests on one
lane with two banks at VLEN 128 and four lanes with one bank at VLEN 256.

Each geometry checks 312 groups covering capacities of eight and sixteen,
element width, operation, rounding mode for reductions and register
overlap. Each group has 100 bits for four masks, five data variants
and five lengths. The lengths are zero, one, half capacity, one short
of capacity and full. The masks are unmasked, empty, alternating and
seeded random. The checker reads the full destination after each trial.
For the 16-bit gather, index width stays fixed as the data width changes.
Overlap controls check destination preservation after a trap.

| Observation per VLEN | Count |
|---|---:|
| Trials including 2,800 reserved overlaps | 31,200 |
| Additional encoding, alignment, rounding and restart controls | 32 |
| Positive-length FP reductions with the empty mask | 4,800 |
| Trials with nonzero FP flags | 5,819 |
| Invalid / inexact / overflow occurrences | 3,557 / 2,747 / 709 |

The flag counts overlap. The reference uses the [scalar exact accumulator](rtl/scalar/cpu05_fp_pkg.sv)
to round each active step. The DUT uses its separate [vector FP lane](rtl/cpu16_fp_lane.sv).
Both sum encodings select a left fold in this implementation. For example,
start a binary32 sum at 2²⁶ and add 1 followed by −2²⁶ in RNE.
The first addition rounds back to 2²⁶ and raises NX. The second gives zero.
Reversing the additions yields one without NX. A mutation that exchanges
the first two sources fails the flag check.

The [UVM test](verification/reductions/cpu16_fold_uvm.sv) uses the stage
sequencer, driver and passive monitor. A separate subscriber calculates
expected results using small integers with exact FP encodings. It samples
coverage after checking four destination stores. Each seed requires all
288 native bins exactly once across nine operations, two precisions,
four masks and four lengths. Each run issued 2,592 commands and checked
1,152 stores. Seeds 1 and 42 observed 7,413 and 7,559 stalled cycles
and 297 and 311 stale replies respectively. Both reported zero UVM
errors and fatals.

The [mutation runner](verification/reductions/mutate.py) compiles four
isolated changes to index width, slide endpoint, reduction order and
signaling-NaN handling. Eight more controls corrupt operands, readback
or flags in the unit, workload and UVM tests. Each must trigger the
expected first failure. The [offline tests](verification/reductions/test_archive.py)
also reject missing bitmap bits, duplicate native bins, stale sources,
wrong measurements and incorrect failures.

V007 covers the specified gather, slide, compression and reduction
families at the widths in the [contract](contract.md). Widening
reductions and the full V extension remain outside this qualification.

## Masks, tail lengths and overlapping operands

The [arithmetic sweep](tb/cpu16_mask_tb.sv) adjusts LMUL to hold VLMAX at
eight. It compares every stored element with the value calculated from
the original sources and destination. Even for agnostic policy, this
implementation chooses the legal undisturbed result. The checker enforces
that choice and checks FP flags only for active elements.

Each of 336 width, form, operation and overlap groups runs all 144
combinations of four mask patterns, four tail/mask policies and nine
lengths from zero to eight. Patterns are all enabled, all disabled,
alternating and seeded random. The destination is disjoint or aliases
the left, right or both vector sources as applicable. The two runs use
seed 42, one lane and two banks at VLEN 128, then four lanes and one
bank at VLEN 256. Their result and flag digests match. This covers the
18 integer and 23 FP single-width arithmetic forms in the contract.
It does not cover future widening, narrowing or predicate destinations.

## Vector floating point

The [FP sequence](tb/cpu16_fp_tb.sv) drives real loads, masks, nonzero
`vstart`, arithmetic and stores. It reads back four elements on every
trial. The [reference](tb/cpu16_fp_reference.sv) translates each operation
into the local scalar package's 4,352-bit exact accumulator. The vector
hardware has a separate bounded-width datapath and decoder. This comparison
does not independently certify the inherited scalar FP implementation.

Each seed (1 and 42) runs at VLEN 128 with four lanes and one bank, and
VLEN 256 with two lanes and two banks. The matching digests cover 16,622
active results per run. The 9,200 directed combinations cross 20 operand
cases, two precisions, five rounding modes, 23 forms and both mask settings.
Cases include signed zeros, subnormals, minimum normal, overflow in both
directions, infinities, signaling and quiet NaNs, invalid products, ties
and cancellation. Each run adds 1,840 randomized trials and 338 controls
for restart, masking, bad boxes, aliases, reserved rounding modes and
boundary behavior. The recorded bitmaps require each case individually.
Eight explicit checks per run distinguish a fused result from two roundings.

A separate six-case check guards against a shared underflow mistake.
Write `N` for the smallest positive normal and `u` for the least positive
subnormal. In round-to-nearest-even, `N - u/2`, `N - u/4` and
`N - 3u/8` all deliver `N`. The first and third set UF and NX. The
second sets NX alone. These checks use literal results and flags for both
precisions, independently of the arithmetic oracle.

## Reset and stale responses

The [standalone sequence](tb/cpu16_reset_tb.sv) resets in idle, compute,
request, response and finish. The last three distinguish loads and stores.
Only response has an accepted outstanding element. Each reachable case
injects a late error at idle, during replacement of the exact same
tag/element/field in a new epoch, and during a stalled completion.
Readback checks cleared vector state and the acknowledged store prefix.

The [host sequence](tb/cpu16_warm_tb.sv) runs three boots on each of two
widths and two seeds. It requests warm reset during the second load
element, then during the second store element on the next boot. It delays
each interrupted response, checks that ownership drains before reset,
and sends a duplicate error with the old external tag during the next
boot's vector load. Each run observes three load and two store retirements,
two stale returns, cleared vector state and persistent memory. This uses a
single blocking provider. Reset during simultaneous peer and translation
traffic remains outside this test.

## Configuration and alignment

The [decoder audit](tb/cpu16_geometry_tb.sv) uses register sets and byte
counts independently of the RTL grouping arithmetic. At each of VLEN 128
and 256 it checked 191,733 configuration cases, 720,896 integer register
alignment cases and 5,947,392 ordinary memory encodings, including 1,884,428
accepted memory forms. It covers all encoded vsetvli immediate types, all
vsetivli type and immediate-AVL pairs, high reserved bits individually,
and both preserve-vl forms over pairs of low-byte types.

[CPU16-V001](verification/configuration-results.json) groups the two
VLENs and all three-bit SEW and LMUL encodings into 128 cells. Each must
pass AVL 0, 1, VLMAX minus 1, VLMAX, VLMAX plus 1 and twice VLMAX, with
a reserved-bit control at all six positions. For unsupported types, which
have no VLMAX, the e8/m1 boundary supplies the six lengths and each must
produce vill. This deterministic decoder census complements the seeded
stateful tests. It covers a finite space of encodings and operand choices.

## Standalone vector runs

Each seed executes 21,586 commands. There are 21,576 completions including
5,120 illegal instructions and 520 synchronous memory traps. Ten commands
are canceled by reset. A further 72 fault-only-first responses trim vl.
The independent byte model checks store data, ordering, field identity,
partial progress, and the resulting configuration. A persistent test
memory exercises aliasing, partial segment stores across reset and a
save, overwrite and restore of all 32 vector registers.

| VLEN | Lanes | Write banks | Seed 1 cycles | Seed 42 cycles |
|---:|---:|---:|---:|---:|
| 128 | 1 | 2 | 573,666 | 573,686 |
| 128 | 2 | 2 | 565,125 | 565,145 |
| 128 | 4 | 2 | 560,904 | 560,929 |
| 256 | 1 | 2 | 815,392 | 815,595 |
| 256 | 2 | 2 | 798,054 | 798,257 |
| 256 | 4 | 1 | 790,824 | 790,952 |
| 256 | 4 | 2 | 789,591 | 789,775 |
| 256 | 4 | 4 | 789,257 | 789,460 |

For a fixed VLEN and seed the memory digests, event counts and checked
activity agree across geometries. At VLEN 256 with four lanes, moving
from one to four banks saves 1,567 and 1,492 cycles respectively. The
schedule includes random stalls, configuration cases, readback and a
serial memory interface. These figures measure this regression only.
The two-lane VLEN 256 synthesis-view simulation also matches both seeds.

## Register bank pressure

The [bank bench](tb/cpu16_banks_tb.sv) runs the same instructions on nine
instances with VLEN 256, LMUL 2 and all combinations of one, two and four
lanes and write banks. Each geometry runs 1,280 trials per seed. Four
element widths, five instructions and four predicate patterns give 80
groups of 16 trials. Instructions include add, subtract, XOR, indexed
gather and scalar slide-down. Trials vary the data, indices, destination
aliasing where allowed, `vl`, `vstart` and stalls. The mask patterns
are unmasked, all off, alternating and seeded random.

An unbanked register image supplies expected operands and results. On
each compute beat the checker counts distinct destination words per bank
to find the longest legal prefix. It checks the retry index, each row,
all byte enables and the enabled data. It compares all 128 register
words after each beat, rejects duplicate or missing element writes,
checks that completion stalls cause no writes and reads back the full
destination group through eight 64-bit stores. Five controls corrupt
the observed byte mask, row, progress, input data or stalled write.

All 23,040 [trial executions](verification/banks/results.json) passed.
The nine configurations produced identical destination digests within
each seed. Each pair of counts below gives seeds 1 and 42 respectively.
Beats count compute cycles only. A conflict forces the unissued suffix
to retry. Multiple elements in one word can share a write.

| Lanes | Banks | Compute beats | Conflicting beats | Most active lanes deferred together | Peak source words per bank |
|---:|---:|---:|---:|---:|---:|
| 1 | 1, 2 or 4 | 14,046 / 13,404 | 0 / 0 | 0 | 2 |
| 2 | 1 | 7,530 / 7,192 | 323 / 316 | 1 | 4 |
| 2 | 2 or 4 | 7,370 / 7,037 | 0 / 0 | 0 | 3 |
| 4 | 1 | 4,545 / 4,389 | 922 / 943 | 3 | 8 |
| 4 | 2 | 4,078 / 3,919 | 180 / 205 | 2 | 5 |
| 4 | 4 | 3,965 / 3,800 | 0 / 0 | 0 | 3 |

At four lanes, four banks saved 580 and 589 compute beats compared
with one bank. The peak read count measures distinct vector source
words requested by active candidate lanes before write arbitration.
It excludes mask and scalar reads. The optional window below tests a
separate, port-limited physical file.

## Widening and speculative chains

Run `make window-sweep CPU=16` to lint and simulate the [issue window](rtl/cpu16_window.sv).
The [SystemVerilog scoreboard](tb/cpu16_window_tb.sv) drives actual CPU16
loads, stores, configuration and arithmetic. It keeps a separate unbanked
byte image, checks every grant and destination byte, and reads back all
six registers in the source and destination groups. It injects stale
responses into the private transfer path and checks that no private
request reaches external memory.

At VLEN 256, seeds 1 and 42 each run the same 240 widening cases on all
nine combinations of 1, 2 and 4 lanes and banks. Independent timing
randomization varies port availability without changing the data stream.
A further 48 kernels per run consume an EMUL 2 result with a regular
`vadd.vv`. The complete readback digests agree across all layouts for
each seed. The table counts cycles in operand collection and private
writeback across the whole bench, excluding snapshot and installation.

| Four lanes | Seed 1 | Seed 42 |
|---|---:|---:|
| One bank | 15,585 | 15,590 |
| Two banks | 8,971 | 8,972 |
| Four banks | 5,829 | 5,823 |

The [record](verification/window/results.json) checks 144 V003 cells.
Each combines a source width, one of four widening operations, a read
or write conflict, an available or stalled port and one, two or four
contending lanes. A conflict requires multiple rows at the same bank.
A single lane can request two source rows or both halves of its result.
The validator requires all three conflict sizes independently on the
four-lane designs with four, two and one banks respectively.

For V008, every run kills after producer element 1, 4 or 8 of eight.
Each cut crosses branch redirect, value misprediction and memory replay
with a forwarded vector add or a scalar extract followed by RV64 ADDI.
The monitor requires that the descendant actually executed, checks the
live epoch, tags, forwarded values and provisional flags, then rejects
any canceled architectural byte, completion or flag. Inexact addition
sets NX in the producer. A signaling NaN sets NV only in the vector child.
An approved clean chain reuses the tags in a new epoch after each squash.
Two more approvals per run check that live flags survive. Each run also
kills a stalled source transfer and resets during a partially executed chain.
These checks use externally supplied recovery events. The integrated
host still serializes its vector instructions.

A separate [passive UVM monitor](verification/window/cpu16_window_uvm.sv)
observes the four-lane, one-bank workload on both seeds. It derives
conflicts from live port requests and reconstructs group order from
accepted commands, resolution identities and completions. Each run
checks 50 approved retirement slots. All 144 native bank cross bins
and 18 native cancellation bins must match the separate SV run count
for count. These replays are excluded from the trial totals above.

Ten [RTL fault injections](verification/window/mutate.py) challenge row
selection, dropped and repeated writes, signed extension, stale epoch
acceptance, bad forwarding, retained flags, premature installation,
retained scalar ancestry and the scalar destination. Each must trigger
its expected first failure. The injected build must also match the
production control run with all faults disabled.

## UVM and checker coverage

The UVM driver and passive monitor run the same command plan and
architectural scoreboard at VLEN 256 with two lanes and two write banks.
The monitor samples accepted transfers and checked completions. The
two seeds each hit 308 of 308 native bins with zero UVM errors and fatals.
One startup cycle differs from the fast harness. The checked event counts
and digests agree. These bins cover the selected tests only.

| Covergroup | Bins | Included cross |
|---|---:|---|
| Masked configuration | 76 | 64 integer SEW, LMUL and policy combinations |
| Exception position | 26 | 16 load/store and restart positions |
| Memory traffic | 144 | 128 direction, addressing mode, field count and mask combinations |
| Widths | 24 | 16 SEW and encoded EEW pairs |
| Fault-only-first | 26 | 16 trap or trim outcomes by field count |
| Integer reduction and compression | 12 | Eight reduction functions and four compression widths |

The first failure of each corrupted RTL build must match the designated
checker. The ten original mutations break mask suppression,
element identity, restart, addition, response epoch, field number,
response field matching, length trimming, packing or write-bank retry.
The [mutation harness](verification/mutations.py) builds a temporary copy
for each case. The [FP controls](verification/fp/run.py) remove the active
element flag gate and drop all vector flags at the scalar boundary.
The first faults are `CPU16_FP_FLAGS` and `CPU16_HOST_FP_FLAGS`,
respectively. All twelve mutations fail at their designated checker.

## Reproduction

When collecting the main record, the verifier checks the pinned Verilator
input manifest against the local source sizes and modification times.
It rejects a simulator that finished linking after its RTL changed and
rejects logs older than the executable. With a custom UVM `BUILD`, pass
`--uvm-dir` pointing to the directory containing the UVM simulator, logs
and coverage files. The offline report requires only the committed
source hashes and records.

Use Verilator 5.054 and Accellera UVM 2020.3.2 from the pinned bootstrap.
The [run record](verification/standalone-results.json) carries the checked
summaries, native covergroup hits, first mutation failures and source
digests. The [configuration record](verification/configuration-results.json)
has its own source and interaction checks. The main record contains 24
runs, comprising 16 lane and bank runs, two synthesis-view simulations,
two UVM runs and four integrated programs. The separate decoder audit,
programs, memory, contention, bank pressure, permutations, masks, FP, reset and negative tests fall outside
that count.

```sh
make bootstrap
make wave3-check CPU=16
make wave3 CPU=16 JOBS=2
# Full regression includes the Wave 3 tests above.
make regress CPU=16 JOBS=2
make report CPU=16
```

Use `make kernel-sweep CPU=16 LINUX_TAR=/path/linux-6.12.60.tar.xz` for new cold boots.
Use `make wave3 CPU=16` to replay the kernel trace and refresh the program, memory, contention, bank,
window, permutation, reduction, mask, FP and reset records. `make wave3-check CPU=16`
validates those records offline.
Run the full regression to include the integrated arithmetic program,
UVM, the integer sweep and the other ten mutations.

The focused root targets are `make workloads CPU=16`,
`make context-sweep CPU=16`, `make restart-sweep CPU=16`,
`make banks-sweep CPU=16`, `make window-sweep CPU=16`,
`make traffic-sweep CPU=16`, `make pressure-sweep CPU=16`,
`make permute-sweep CPU=16` and `make reduction-sweep CPU=16`.
The [program runner](verification/programs/run.py)
checks the elaboration manifest and log timestamps at collection. The
offline checks compare source hashes and require the full inventory of
observed cases, including per-run totals.

For individual stage targets, use `make -C cores/cpu16` with `geometry`,
`ooo-regress`, `matrix`, `hardware-test`, `uvm` or `mutation`. Use
`SEEDS='1 42'` for the two-seed standalone and UVM targets. After fresh
runs, refresh records from the root with the commands below. Each command
validates its inputs before replacing the record.

```sh
python3 cores/cpu16/verification/configuration.py --record --verilator .tools/python/verilator/bin/verilator
python3 tools/standalone-results.py 16 --record --verilator .tools/python/verilator/bin/verilator
```
