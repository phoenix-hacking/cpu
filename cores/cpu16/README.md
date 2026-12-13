# CPU16 — RVV vector processor

**CPU16 runs integer and floating-point vector instructions on a local
four- or six-wide out-of-order host.** The [integrated file list](ooo.f) includes the complete scalar RTL
in this directory. The [unit file list](rtl.f) is a smaller build for
datapath experiments and UVM. Both implement the same [subset](contract.md).
See [validation](validation.md) and [remaining work](wave-plan.md).

```sh
make bootstrap
make wave3-check CPU=16
make workloads CPU=16
make restart-sweep CPU=16
make context-sweep CPU=16
make kernel-replay CPU=16
make permute-sweep CPU=16
make reduction-sweep CPU=16
make banks-sweep CPU=16
make window-sweep CPU=16
make traffic-sweep CPU=16
make pressure-sweep CPU=16
make wave3 CPU=16 JOBS=2
make test CPU=16 SEED=42
make uvm CPU=16 SEED=1
make -C cores/cpu16 ooo-regress
make -C cores/cpu16 test LANES=4 WRITE_BANKS=1
make regress CPU=16
make report CPU=16
```

## Run a program

Start with `make workloads CPU=16`. The [program generator](tb/cpu16_workloads_tb.sv)
places RV64 instructions and data in the [host memory model](tb/cpu16_program.svh).
Follow the 19-element checksum. Each `vsetvli` returns the length for
that iteration. CPU16 uses it to advance the pointer and decrease the
remaining element count. A reduction carries the running sum in v9[0].
Compare the number of retirements and cycles with the scalar loop in
[the results](validation.md#executable-workloads).

For a program that combines gathers, slides and floating-point reductions,
run `make reduction-sweep CPU=16`. The [three-point stencil](tb/cpu16_stencil_tb.sv)
uses neighboring samples across block boundaries. Look at the last
three samples of each precision. A downward slide must insert the next
sample at the end of the active vector even when `vl` is short.

Try `make restart-sweep CPU=16` to see what survives a fault. The
[handler](tb/cpu16_restart_tb.sv) snapshots the destination before
repairing the mapping or access rights. The [context program](tb/cpu16_context_tb.sv)
also preserves nonzero `vstart`, this time across two supervisor contexts.

Use `make kernel-replay CPU=16` for the archived [early Linux test](validation.md#early-linux-vector-switches).
For fresh cold boots, supply the pinned kernel archive as described in
the [reproduction guide](verification/kernel/README.md). Both hosts execute
Linux's vector helpers in supervisor mode and stop before userspace.

Use `make banks-sweep CPU=16` to compare the same randomized instructions
on [nine register-file layouts](validation.md#register-bank-pressure).
Use `make window-sweep CPU=16` to exercise the optional
[issue window](rtl/cpu16_window.sv). Follow a widening add through
the [physical banks](rtl/cpu16_versions.sv) and back into an ordinary
vector add. Then follow the first element of a speculative FP add into
a vector consumer or a scalar extract and RV64 ADDI. The
[scoreboard](tb/cpu16_window_tb.sv) checks the effect of canceling
that chain. The regular out-of-order host retains its serial issue policy.

Run `make traffic-sweep CPU=16` to inspect how a snoop forces a load
to replay while its old response is in flight. In
`make pressure-sweep CPU=16`, [two harts](tb/cpu16_pressure_tb.sv)
exchange a result through shared memory while a second walker and a
DMA writer compete for service. The [observed waits](validation.md#two-hart-contention)
depend on the provider's grant period. The root target `make wave3 CPU=16`
includes these campaigns and the arithmetic and reset suites.

## Follow a vector instruction through the core

Start at [decode](rtl/scalar/cpu08_decode.sv) and follow a serializing
instruction through the [ROB](rtl/scalar/cpu15_replay_backend.sv) to the
[service](rtl/scalar/cpu16_service.sv). The service uses the ROB token as
the command tag. For a load, the [sequencer](rtl/cpu16_core.sv) issues one
field at a time. The shared walker translates each address, and the service
checks access permissions and returns the field to the vector register file.
The scalar ROB receives one result for the instruction.

The [mixed program](tb/cpu16_ooo_tb.sv) places the start of an eight-element
16-bit load six bytes before a page boundary. The next page starts unmapped.
Its trap handler reads `vstart`, installs the missing mapping, executes
`sfence.vma` and returns. After a scalar-dependent `vadd.vx`, the provider
rejects a store once. Check the external transfers and the scalar loads
afterward to see which elements survived both retries. Use
`make -C cores/cpu16 ooo-test WIDTH=4 SEED=42` for a single run.

## Follow a floating-point result

Try `make -C cores/cpu16 fp-test SEED=42`. The [FP test](tb/cpu16_fp_tb.sv)
loads vectors, sets the mask and restart index, then reads results through
vector stores. Look for case 16 of `vfmacc.vv`. For binary32, choose
`u = 2^-23`. The product of `1 + u` and `1 - u` rounds to one in RNE.
A separate subtraction of one would therefore give zero. A fused operation
keeps the full product until after the subtraction and returns `-2^-46`.

Compare the [128-bit alignment datapath](rtl/cpu16_fp_lane.sv) with the
[independent exact reference](tb/cpu16_fp_reference.sv). Follow the five
exception bits from a live element through the completion token to
`fflags` at retirement. A masked signaling NaN must leave those bits alone.
The [arithmetic coverage record](verification/fp/results.json) tracks
both precisions and all five rounding modes. The [reduction results](validation.md#floating-point-reductions-and-permutations)
show how accumulation order affects both the numeric result and the
accrued exception flags.

## Why this machine exists

A wide scalar backend repeatedly fetches, renames, and schedules the same loop body for adjacent elements. CPU16 amortizes that control work across a vector. The local scalar host retains CPU15 mechanisms, while vector retirement serializes at the ROB head. The [verification plan](verification.md) distinguishes optional window execution, the early Linux kernel test and the remaining graduation work. The architectural contract covers a subset of the ratified RISC-V V extension. The physical lane count is an implementation parameter. The [V specification](https://docs.riscv.org/reference/isa/unpriv/v-st-ext.html) is normative, while [Ara](https://github.com/pulp-platform/ara) is an inspectable SystemVerilog implementation reference.

The project report **Floating Point, SIMD, Vector, and Matrix Execution** explains why numerical semantics precede throughput. Study its vector register grouping, masking, restart, and local-data-reuse sections. Historical register-vector machines introduced pipelined vector operations and chaining; fixed-width SIMD later made packed arithmetic common. RVV lets software discover a suitable active length without hard-coding the implementation's datapath width.

## Separate the three widths

`VLEN` is bits per architectural vector register. `SEW` selects element width; `LMUL` groups registers, giving `VLMAX = LMUL × VLEN / SEW`. Physical lanes determine how many elements the machine services per beat. For a teaching configuration with VLEN=256, SEW=32, LMUL=1, and two 32-bit arithmetic lanes, eight elements occupy four beats. Another legal lane configuration can execute the same instruction over a different number of cycles without changing its result.

`vl` selects active elements. `vtype` also declares tail and mask behavior. An undisturbed destination requires preserving inactive elements, creating a real old-destination dependency. Agnostic policy permits the specified set of outcomes; it does not permit arbitrary corruption of active elements. The checker must understand allowed nondeterminism rather than incorrectly demanding equality for every agnostic bit. Register-group alignment, widening/narrowing overlap, and unsupported configurations need explicit decode rules.

## Work an interrupted vector load

Let a vector load target eight 32-bit elements across a page boundary. Elements 0–4 complete; element 5 faults. The vector unit records the architecturally required partial progress and `vstart=5`, reports the precise fault PC/cause, and prevents younger instructions from committing across that boundary. After software repairs the mapping, restart begins at the specified element; it must not repeat earlier visible stores or lose undisturbed destination elements.

A first implementation may execute elements conservatively in order and drain outstanding requests before reporting the fault. Higher concurrency requires tracking each element's identity, completion, exception, and visibility. Segment accesses, fault-only-first loads, indexed operations, and overlapping stores have distinct specification rules; do not generalize this example into one universal restart algorithm. A mask-disabled element must not generate a memory fault or contribute FP flags. The [official vector memory and exception sections](https://docs.riscv.org/reference/isa/unpriv/v-st-ext.html) govern each instruction class.

## Build the datapath and control

Create `v_dispatch`, `vregfile`, `vector_lane[N]`, and `vcommit` with one active instruction before adding overlap. The sequencer expands an architectural operation into element groups carrying instruction, element, and epoch identity. Bank the vector register file deliberately; count read/write demand for multiply-accumulate and masked merge instead of assuming every lane has free ports.

Add `vlsu` with unit-stride accesses first, then strided and indexed memory. Coalesce compatible requests without discarding byte masks, translation attributes, or fault attribution. `mask_unit`, `slide_unit`, and `reduction` introduce communication between lanes. Chaining can forward a produced group to a consumer before the whole vector finishes, but recovery must invalidate the entire relevant dependence chain.

FP operations inherit F/D rounding and accrued-flag semantics. An FMA has one final rounding; a separately rounded multiply plus add is a different operation. Define the permitted order for each reduction, including ordered versus unordered variants. Do not silently enable flush-to-zero to match an x86 benchmark. Agner Fog's SIMD chapters are useful evidence about physical widths and cross-lane costs, not a substitute for RVV semantics.

The early Linux test checks save and restore of all vector registers and control fields. General OS qualification still requires automatic vector discovery, normal scheduler operation, process isolation and signal handling. Compiler-generated binaries are workloads. Hardware and verification models remain SystemVerilog.

## Measure and demonstrate mastery

Sweep VLEN, lane count, VRF banks, and LSU ports independently. Measure elements/cycle, active-lane utilization, register-bank stalls, useful bytes/cycle, gather latency, and energy estimates for contiguous arithmetic, reductions, permutes, masked tails, and pointer-indexed gathers. Compare scalar execution and several legal vector configurations; longer registers need not improve short or memory-bound loops.

Graduate when active-element results and flags match the independent architectural model, restart preserves defined partial progress, masks suppress forbidden accesses, and Linux switches vector contexts under interrupts. Explain a case where doubling arithmetic lanes does not improve performance because register bandwidth, permutation traffic, or translation is the limiting resource.

## Evidence and assessment

Use the [source inventory](../../docs/sources.md) to distinguish normative specifications, research proposals, vendor disclosures, and measured inference. Complete the [stage verification plan](verification.md), [cumulative verification contract](../../docs/verification.md), [UVM workflow](../../docs/uvm.md), and [assessment gates](../../docs/assessment.md). Historical comparisons are mechanisms to study; this remains a RISC-V implementation.
