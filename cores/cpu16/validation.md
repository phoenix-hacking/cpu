# CPU16 measured results

Wave 3 is underway alongside the remaining Wave 2 integration work.
The record uses `wave` for the last completed milestone and `active_wave`
for current work. Five of twelve stage scenarios have source-bound
checks for the [implemented profile](contract.md). Seven scenarios and
the cumulative graduation gate remain open in the
[requirements register](verification/requirements.json).

| Requirement | Checked evidence | Scope |
|---|---|---|
| V001 | [Configuration](verification/configuration-results.json) | 128 type groups with 12 AVL checks each |
| V002 | [Masks and aliasing](verification/masks/results.json) | 48,384 cases at each VLEN |
| V006 | [Vector FP](verification/fp/results.json) | 11,378 operations per run, four runs |
| V010 | [Reset](verification/reset/results.json) | 24 standalone cases and eight host warm resets |
| V012 | [Checker sensitivity](verification/standalone-results.json) | Twelve targeted mutations and trace comparisons |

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
provider is single-hart and blocking. Speculative vector chaining,
concurrent peer traffic, the complete V instruction set and Linux context
switching remain unqualified.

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
single blocking provider. Concurrent peer and translation traffic are open.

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
two UVM runs and four integrated programs. The separate decoder audit
and the mask, FP, reset and negative tests fall outside that count.

```sh
make bootstrap
make wave3-check CPU=16
make wave3 CPU=16 JOBS=2
# Full regression includes the Wave 3 tests above.
make regress CPU=16 JOBS=2
make report CPU=16
```

For just the new tests, `make wave3 CPU=16` refreshes the mask, FP and
reset records. `make wave3-check CPU=16` validates those records offline.
Run the full regression to include the integrated arithmetic program,
UVM, the integer sweep and the other ten mutations.

For individual targets, use `make -C cores/cpu16` with `geometry`,
`ooo-regress`, `matrix`, `hardware-test`, `uvm` or `mutation`. Use
`SEEDS='1 42'` for the two-seed standalone and UVM targets. After fresh
runs, refresh records from the root with the commands below. Each command
validates its inputs before replacing the record.

```sh
python3 cores/cpu16/verification/configuration.py --record --verilator .tools/python/verilator/bin/verilator
python3 tools/standalone-results.py 16 --record --verilator .tools/python/verilator/bin/verilator
```
