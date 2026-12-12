# CPU16 — RVV vector processor

**Wave one runs independently.** The [integer vector execution unit](contract.md) accepts RVV instructions from an irrevocable scalar command port. Read the [validation results](validation.md) and [remaining milestones](wave-plan.md). The scalar CPU15 integration described below is pending.

```sh
make bootstrap
make test CPU=16 SEED=42
make uvm CPU=16 SEED=1
make regress CPU=16
```

## Why this machine exists

A wide scalar backend repeatedly fetches, renames, and schedules the same loop body for adjacent elements. CPU16 amortizes that control work across a vector while keeping CPU15 speculation and all inherited privileged, FP, memory-ordering, coherence, and Linux behavior. The architectural contract is the selected ratified RISC-V V extension configuration; the physical lane count is an implementation parameter. The [V specification](https://docs.riscv.org/reference/isa/unpriv/v-st-ext.html) is normative, while [Ara](https://github.com/pulp-platform/ara) is an inspectable SystemVerilog implementation reference.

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

Linux support now includes vector discovery, full vector context save/restore, `vtype`, `vl`, `vstart`, and required status controls. A user process cannot observe the previous process's vector state. Compiler-generated binaries are workloads; hardware and verification/reference components remain SystemVerilog.

## Measure and demonstrate mastery

Sweep VLEN, lane count, VRF banks, and LSU ports independently. Measure elements/cycle, active-lane utilization, register-bank stalls, useful bytes/cycle, gather latency, and energy estimates for contiguous arithmetic, reductions, permutes, masked tails, and pointer-indexed gathers. Compare scalar execution and several legal vector configurations; longer registers need not improve short or memory-bound loops.

Graduate when active-element results and flags match the independent architectural model, restart preserves defined partial progress, masks suppress forbidden accesses, and Linux switches vector contexts under interrupts. Explain a case where doubling arithmetic lanes does not improve performance because register bandwidth, permutation traffic, or translation is the limiting resource.

## Evidence and assessment

Use the [source inventory](../../docs/sources.md) to distinguish normative specifications, research proposals, vendor disclosures, and measured inference. Complete the [stage verification plan](verification.md), [cumulative verification contract](../../docs/verification.md), [UVM workflow](../../docs/uvm.md), and [assessment gates](../../docs/assessment.md). Historical comparisons are mechanisms to study; this remains a RISC-V implementation.
