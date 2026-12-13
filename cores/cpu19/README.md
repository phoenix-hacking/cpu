# CPU19 — Sixteen-core mesh manycore

**Waves 1 and 2 are implemented.** The [mesh](rtl/cpu19_core.sv) connects 16 endpoints with 48 directed links. The [system](rtl/cpu19_system.sv) adds 16 local SMT2 processors and 16 directory homes. Its 32 harts execute a machine-mode handoff and a shared atomic increment. The [contract](contract.md) distinguishes that limited platform from the full curriculum target below.

Read the [results](validation.md), [wave plan](wave-plan.md) and [original scenarios](verification.md). From the repository root, use `make report CPU=19` for the checked-in records. For fresh runs, install the repository toolchain with `make bootstrap` and use the following commands.

```sh
make wave1 CPU=19 JOBS=4
make wave2 CPU=19 JOBS=4
make system CPU=19 SEED=73
make rtl-mutation CPU=19
```

Wave 2 includes Wave 1. The [ordered sources](system.f) stay inside this folder, including the inherited scalar and vector blocks. A detached copy accepts `make check` and `make wave2 VERILATOR=/path/to/verilator UVM_HOME=/path/to/uvm`. The platform, retrain and full coherence graduation gates remain open.

## Why wires become a network

CPU19 places sixteen physical cores in a 4×4 mesh, normally exposing thirty-two harts with inherited SMT2. Coherence, interrupts, memory requests, and responses now traverse explicit routers. The teaching question is how finite buffers and shared links deliver messages without loss, duplication, or a dependency cycle. [Dally and Towles, Route Packets, Not Wires](https://ziyang.eecs.umich.edu/~dickrp/aeos/reading/dally-noc.pdf), motivates structured on-chip communication; the exercise implements a modest digital network in SystemVerilog, not the paper's process-specific electrical estimates.

A packet represents one protocol message. A flit is the unit of buffering and link flow control. In wormhole flow control, a header chooses a route and later flits occupy a connected sequence of buffers; a blocked tail can therefore hold resources several routers away. A virtual channel gives a separate queue and allocation state on a shared physical link. It does not create extra wire bandwidth.

## Trace a blocked response

Begin with deterministic XY routing: move horizontally to the destination column, then vertically to its row. Define the channel-dependency graph, including virtual channels and any local injection/ejection resources. The routing proof covers channel dependencies under its assumptions. Coherence can still deadlock when a controller waits for a response while its buffers are filled by requests that need that controller to advance.

For example, a home cannot complete a write grant until a dirty owner returns data. If request packets consume every response staging slot, the owner cannot inject that data and the home cannot release the resources held by the requests. Assign suitable traffic classes and reserved progress resources; separate virtual channels are useful only when allocation and endpoint queues preserve that separation. Draw the complete protocol-plus-network dependency graph before claiming deadlock freedom.

Follow one credit as carefully as one data flit. A sender consumes a credit exactly when the transfer is accepted. The receiver returns it exactly when the corresponding downstream slot becomes reusable. At any instant, capacity is distributed among occupied/reserved slots, usable credits, and credits or flits in flight under the chosen link pipeline. Write the conservation equation for that implementation, including pipeline state; a convenient but incomplete two-counter equation can miss an overflow. Reset must drain or reinitialize both ends consistently before traffic resumes.

## Incremental SystemVerilog construction

Implement `route_compute`, one `input_vc`, and `credit_mgr` before building `router`. Add `switch_alloc` and `crossbar` with independent output arbitration and explicit header/body/tail rules. A packet retains its assigned output virtual channel until its tail releases it. Prevent a stalled winner from changing payload while valid remains asserted. Parameterize dimensions, flit width, queue depth, and virtual-channel count, but first verify one concrete configuration.

The `network_adapter` serializes coherence messages, retains transaction identity, and checks packet framing on reassembly. A common flit carries source, destination, virtual channel, message type, transaction identity, payload, and last indication; fields may reside only in headers if the contract says how subsequent flits inherit them. `noc_mesh` wires boundaries and local ports. Invalid destinations produce a defined error rather than disappearing. Preserve response ordering only where the higher-level protocol requires it; the transaction scoreboard must handle legal reordering elsewhere.

Use round-robin or age-aware arbitration with explicit progress assumptions. A fairness bound must account for packet length, downstream availability, and competing traffic. No arbiter can promise delivery when the sink never accepts. Keep interrupt traffic and coherence responses observable so a memory flood cannot hide starvation.

## Experiments that expose the design

Measure zero-load latency against hop count, then sweep offered load through saturation using uniform, nearest-neighbor, transpose, hotspot, and coherent application traffic. Report useful payload bandwidth, per-link utilization, p50/p95/p99 latency, buffer occupancy, head-of-line blocking, and fairness. Count complete messages and bytes, not merely flits injected. A network that accepts requests quickly but accumulates undelivered responses is not faster.

Ablate virtual-channel count, buffer depth, arbitration policy, and packet width with fixed total storage or link budget where possible. Separate simulated cycles from implementation timing; if a wider crossbar reduces achievable clock frequency, report both. Exercise the complete CPU18 directory protocol near saturation, including dirty eviction, interrupts, atomics, and page-table traffic.

The exit gate requires an end-to-end identity scoreboard, exact credit accounting, framing and route assertions, validated dependency analysis, and a reset/retrain contract. Show a mutation that returns a credit twice and another that merges response traffic into a blocking request class; the relevant overflow or progress checker must detect each. Only then promote the sixteen-core Linux configuration.

## Evidence and assessment

Use the [source inventory](../../docs/sources.md) to distinguish normative specifications, research proposals, vendor disclosures, and measured inference. Complete the [stage verification plan](verification.md), [cumulative verification contract](../../docs/verification.md), [UVM workflow](../../docs/uvm.md), and [assessment gates](../../docs/assessment.md). Historical comparisons are mechanisms to study; this remains a RISC-V implementation.
