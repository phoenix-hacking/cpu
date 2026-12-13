# CPU27 — Frontier large-window processor

**Implemented and checked for the declared finite curriculum scope.** CPU27 starts from the cumulative CPU26 system and uses a single-clock, single-die coherent fabric. Its two-thread research core reaches 512 live ROB positions and eight-wide issue and retirement. See the [implementation contract](contract.md), [measured results](validation.md) and [scenario bindings](verification/requirements.json).

## Build and verify

Run from the repository root with the [pinned tools](../../docs/uvm.md). The SAT target also uses Pyosys 0.71.post40.

```sh
make test CPU=27 JOBS=3
make uvm CPU=27
make combined CPU=27 JOBS=3
make scale CPU=27 JOBS=3
make formal CPU=27
make hardware-check CPU=27
make graduation CPU=27
make qualification CPU=27 JOBS=3 LINUX_TAR=/path/to/linux-6.12.60.tar.xz
```

For a prebuilt, pinned kernel, supply `GUEST_DIR=/absolute/path/to/guest/build` in place of `LINUX_TAR`. From a detached CPU27 folder use `make test`, `make combined`, `make regress` or `make report`. Point `UVM_HOME` at the Accellera tree. [rtl.f](rtl.f) defines the inherited kernel platform. Append [extension.f](extension.f) for the integrated [cpu27_system](rtl/cpu27_system.sv). The [window list](window.f) isolates the decoded backend.

## Design questions

The original design exercise below explains the hypotheses tested by this implementation.

## Why logical capacity and fast selection diverge

CPU27 investigates an eight-wide large-core target with roughly 384–512 ROB entries. The integrated test measures logical capacity. Throughput at a given physical budget remains a research question. Earlier stages teach that increasing the ROB alone does not create useful parallelism when the issue queue, physical registers, load/store resources, front end, or memory system saturate first. A larger associative scheduler also increases comparison, selection, wiring and operand-delivery costs.

The project reports and [Agner Fog's measured microarchitecture study](https://www.agner.org/optimize/microarchitecture.pdf), particularly the generation-specific scheduler/transport discussions, motivate measuring the whole path. The [ISCA 2026 program](https://www.iscaconf.org/isca2026/program/) identifies hierarchical issue-queue wakeup as an active research topic. A listed paper is evidence of research activity, not evidence that this repository implements its design or matches an undisclosed commercial core.

## Follow a consumer outside the fast window

Separate a small `active_iq` that performs timing-critical wakeup/select from a larger `backing_window` that holds waiting work. A consumer of physical register P is initially in the backing window. Its producer completes before that consumer is promoted. If wakeup only broadcasts to active entries, the consumer may later wait forever for a result that already happened.

Retain readiness in an authoritative structure and/or dependency index that covers every live consumer. On promotion, combine stored operand readiness with same-cycle completions before deciding eligibility. Consider all orderings: producer completes before promotion, during promotion, after promotion, or on a cycle that also squashes the consumer. Full physical-register generation and instruction epoch prevent a late old producer from waking a new instruction that reused P. The invariant is not merely that every broadcast reaches a comparator; it is that every live consumer eventually observes its actual producer's availability.

Promotion policy also needs fairness. Favoring ready or short-distance chains can help throughput, but an older blocked instruction must not be denied the resources needed to unblock the ROB. Keep age ordering for retirement even though physical storage is hierarchical. An eight-instruction commit group is a contiguous eligible prefix of the oldest instructions; exceptions or unvalidated speculation stop the prefix at the correct boundary.

## Register lifetime is a proof obligation

Start with the previous conservative physical-register reclamation policy. Then study `early_release`: a physical value may be dead to the current rename map yet still be required by a checkpoint, an unissued consumer, a replay path, vector partial progress, or an outstanding result identity. Enumerate all references before freeing it. A reference count is only as correct as its increment/decrement events, including simultaneous squash, promotion and replay.

Work a branch example: P is superseded on the predicted path but the branch checkpoint still maps the architectural register to P. Early release and reuse would make recovery restore the wrong value. Preserve checkpoint ownership or adopt a proven reconstruction scheme. Test exactly the cycle where the last apparent ordinary consumer reads P while recovery is selected. Optimization comes after a precise lifetime model.

## Incremental SystemVerilog construction

Build `backing_window` and `promotion_ctrl` around the existing scheduler without changing the ISA. Add `dep_index` and `hier_wakeup`, then compare an indexed readiness mechanism with a broad broadcast baseline. Define bounded fanout, pipeline stages, operand bank placement, and bypass paths. `selective_recover` must coordinate active and backing entries, LSQ state, vector operations, checkpoints, and SMT identities. Add `early_release` as an independently switchable experiment.

Preserve per-hart precise retirement and resource accounting, coherent memory, Linux, virtualization, vector semantics, RAS, and all earlier reset contracts. Large counters and circular pointers need explicit wrap proofs. Increasing capacity can expose an old generation-width assumption even if no logic equation changed.

## Measure an equal-budget hypothesis

Compare ROB-only, IQ-only, PRF-only, hierarchical scheduling, and early release separately before combining them. Use dependence chains, independent ALU work, branch-heavy code, long-latency misses, vector mixes, and antagonistic SMT pairs. Record useful IPC, active/backing occupancy, promotion delay, dependent issue distance, lost-opportunity cycles, MPKI, recovery cost, and register pressure.

Measure synthesis timing and area under the same constraints where a flow is available. Report IPC alongside Fmax, SRAM/CAM bits, wiring/port estimates and energy per instruction. A wider scheduler that gains IPC but loses clock frequency may reduce instruction throughput. Equal-area and equal-power comparisons need a named estimation method; simulated cycle counts alone cannot establish either budget.

The exit gate is no lost wakeup, no premature reuse, precise age/prefix retirement, bounded promotion service under stated assumptions, and complete inherited system regressions. A mutation that drops completion-during-promotion or ignores a checkpoint reference must fail deterministically. Publish negative results and the timing cost of each added mechanism before describing this as a useful frontier design.

## Evidence and assessment

Use the [source inventory](../../docs/sources.md) to distinguish normative specifications, research proposals, vendor disclosures, and measured inference. Complete the [stage verification plan](verification.md), [cumulative verification contract](../../docs/verification.md), [UVM workflow](../../docs/uvm.md), and [assessment gates](../../docs/assessment.md). Historical comparisons are mechanisms to study; this remains a RISC-V implementation.
