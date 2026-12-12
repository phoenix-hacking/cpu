# CPU16 measured results

The integer vector engine runs standalone and in the local out-of-order
host. Wave one is complete and wave two is in progress. The record uses
`wave` for the last completed milestone and `active_wave` for the current
integration work. One of the twelve stage scenarios is checked at its stated scope.
Eleven scenarios and the cumulative graduation gate remain open in the
[requirements register](verification/requirements.json).

## Integrated program

The [SystemVerilog program and checker](tb/cpu16_ooo_tb.sv) observe
retirement and physical memory traffic. All four runs used VLEN 256, two
lanes, two write banks and the conservative memory policy. The bus and
retirement ports had seeded stalls. Each combination of width 4 or 6 and
seed 1 or 42 produced 50 retirement records including three traps.

| Event | Observed result |
|---|---|
| Configuration with VS disabled | Illegal instruction, followed by trap-handler recovery and explicit enable |
| Eight halfwords crossing an Sv39 page | The missing second page faults at virtual address 0x1000 with vstart 3. The handler installs a leaf, fences and retries. Each physical element was read once. |
| Scalar-dependent vector addition | Adding x6 to v8 gives the sequence 11 through 18 in v9. |
| One rejected vector store | Access fault at 0x1044 with vstart 2. Nine attempts produced exactly eight successful halfword writes. |
| Scalar observation | A scalar load before the store reads the old value. Two scalar loads after restart read the updated bytes. The program checks vlenb, vtype, vl, vstart, vcsr aliases, VS dirty and SD. |

This is one directed machine-mode program using MPRV for user-address
translation. It exercises the real ROB, MMU, PMP and scalar service. The
provider is single-hart and blocking. Speculative vector chaining,
concurrent peer traffic, integrated warm reset, vector FP and Linux
context switching remain unqualified.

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
checker. All ten mutations were rejected. They break mask suppression,
element identity, restart, addition, response epoch, field number,
response field matching, length trimming, packing or write-bank retry.
The [mutation harness](verification/mutations.py) builds a temporary copy
for each case. The normal RTL stays unchanged.

## Reproduction

Use Verilator 5.054 and Accellera UVM 2020.3.2 from the pinned bootstrap.
The [run record](verification/standalone-results.json) carries the checked
summaries, native covergroup hits, first mutation failures and source
digests. The [configuration record](verification/configuration-results.json)
has its own source and interaction checks. The main record contains 24
runs, comprising 16 lane and bank runs, two synthesis-view simulations,
two UVM runs and four integrated programs. The separate decoder audit
and ten negative tests fall outside that count.

```sh
make bootstrap
make regress CPU=16 JOBS=2
make report CPU=16
```

For individual targets, use `make -C cores/cpu16` with `geometry`,
`ooo-regress`, `matrix`, `hardware-test`, `uvm` or `mutation`. Use
`SEEDS='1 42'` for the two-seed standalone and UVM targets. After fresh
runs, refresh records from the root with the commands below. Each command
validates its inputs before replacing the record.

```sh
python3 cores/cpu16/verification/configuration.py --record --verilator .tools/python/verilator/bin/verilator
python3 tools/standalone-results.py 16 --record --verilator .tools/python/verilator/bin/verilator
```
