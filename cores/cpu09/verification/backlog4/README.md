# CPU9 fourth backlog: serial safety and graduation evidence

The original requirement IDs, titles and interaction sentences are preserved.
This batch closes V011 and G002, G004, G005 and G006 after actual
execution and portable review. G007, G008 and G009 remain open. It makes no
formal, OS, unrestricted ISA or physical-signoff claim.

## Serial request boundary

`backend_shared.svh` retains the independent accepted-program ledger from the
previous backend archive, in a separate source copy. Accepted instruction age,
source versions/values, result ownership, architectural registers and ordered
retirement are independently tracked. CPU9 additionally checks its live tag
maps; CPU10 checks exact physical-register ownership, free sets and mappings.
Every actual serial-unit request must name the oldest live instruction.

The backend executes 96 finite cells. CPU8/10 cross four ordinary/device
load/store classes, older unresolved ALU/divide/FP, success/memory-fault/drained
interrupt, completed/incomplete younger arithmetic and one/seven-cycle waits.
CPU9 instead crosses four store address/data readiness states, alias/nonalias,
no MMIO/read/write, branch survive/squash and two response waits. Its load
cannot issue until the older accepted store completes and retires; the MMIO
request cannot pass the older load. Independent non-memory arithmetic is
allowed to complete while the head is unresolved.

These are backend protocol tests with deliberately opaque execution values.
They do not claim to implement ISA arithmetic or address generation in a Python
model. The real-core companion supplies the actual ISA/memory/interrupt checks.
The original supported contract serializes all memory/CSR/atomic/device work
at the actual queue head. It contains no speculative LSQ. There is no legal
“younger serial side effect followed by squash” cell: zero accepted side
effects is the verified outcome. Frontend interrupts drain accepted backend
work before presenting their fault uop. The backend's interrupt injection
models that legal boundary; external IRQ inputs are checked separately.

## Actual ISA integration

`cpu09_backlog4_core_tb.sv` instantiates an exact checked transformation of
production `cpu09_core`: the normal mode connects the unmodified frontend and
backend as before. The additional baseline mode gates only the public dispatch
handshake so that one instruction is live. No DUT register or internal state is
forced. The wrapper transformation is regenerated and compared byte for byte
by the portable checker.

The core executes 96 finite integration cells and five controlled workloads.
The direct memory agent records every accepted physical request; its byte state
is separate from `cpu05_ref_pkg`'s independent ISA memory. Every retirement,
integer/FP destination, memory record, trap and final CSR value is checked.
CPU8/10 cross ordinary/device load/store, normal/misaligned-fault/external-IRQ,
younger arithmetic padding and response delay. An IRQ is asserted at actual
target-memory acceptance, and the later precise interrupt is checked after
accepted work drains. CPU9 crosses actual address/data producer dependencies,
load alias, device kind, branch squash and response delay. A separate CPU9
supplement counts device reads as side effects, requires actual store-before-
load order and checks exactly one surviving device request or zero squashed
requests in every one of its 96 cells.

MMIO in these tests means the external side-effect boundary at address
0x10000000. It is not a claim about a complete interrupt controller or OS device
stack. The canonical inherited/SMP tiers separately exercise production caches,
coherence, translation, atomics and platform interrupt behavior.

## Controlled work and reached limits

For five ISA workloads the normal and gated modes execute exactly the same
instruction bytes. The checker compares every complete retirement record,
all final integer and FP registers, and the complete byte-memory domain and
values. Memory latency is fixed and identical across the modes. This is a
controlled concurrency ablation, not a comparison of different random bus
schedules or a hardware frequency/area claim.

A targeted workload holds an iterative divide at the head while twenty
independent destination registers are offered. CPU8/9 must actually reach
queue occupancy eight, observe full cycles and record blocked dispatch.
CPU10 uses 36 integer/36 FP physical registers and must actually observe zero
free integer registers and blocked allocation. The other workloads exercise
versions, FP copies, serialized memory and compressed fetch. The raw
`CPU09_BACKLOG4_PERFORMANCE` rows provide measured cycle counts and pressure
witnesses for both modes. The one-instruction mode must have occupancy at most
one and more elapsed cycles for equal work.

## Original regressions and exact failure/repair

The regression archive executes every declared `sources.json` run, including
fast, inherited ISA, coherent platform, unit/reduced-unit where declared,
iterative execution, all 32 positive native UVM classes/seeds and both native
checker controls. Complete source/build/command/executable receipts and raw
output are retained. The native-UVM launcher records the pinned Z3 path,
version, binary digest and environment before each actual execution. A missing
host solver setup is not an expected checker rejection and cannot qualify.

The new backend deliberately compiles a copy of production RTL with only its
serial-head authorization predicate removed. The unchanged independent ledger
must fail exactly at `B4_SERIAL`. Restoring the original source and replaying
all cells must produce identical passing measurements. Separately corrupting
an observed retirement value must fail exactly at `B4_RETIRE`; the real ISA
observer corruption must fail exactly at `B4_CORE_ISA`. Negative executions
never contribute positive functional coverage.

G004 is accepted only after all twelve original V rows have valid positive
interaction evidence and the supported-interface exclusions have an explicit
source-bound review. In particular CPU10's G004 validates all its existing V
rows, including the earlier serial-memory evidence, rather than assuming its
already checked statuses are sufficient.

## Reproduction

```sh
python3 tools/cpu07-10-backlog4-regression-environment.py --cpu 9 --jobs 1
python3 tools/cpu08-10-backlog4.py run --cpu 9 --jobs 1
python3 tools/cpu08-10-backlog4-core.py run --cpu 9 --jobs 1
python3 tools/cpu09-backlog4-mmio.py run --jobs 1
python3 tools/cpu07-10-backlog4-closures.py check --cpu 9
```

The final portable checker needs no simulator, solver or build directory.
It reconstructs canonical commands, re-parses exact positive/negative outcomes,
checks the complete artifact inventory and all mandatory interaction bindings.
Its `self-test` command rejects altered command, source, cell, negative-control
and graduation records.
