# CPU4 — Protected MCU SoC

**Independent build** · `make local-lint` · `make local-hardware` · `make local-fast` · `make local-uvm`

[Build and verification notes](../../docs/standalone.md) distinguish the current source checks from the earlier qualification records.

**Status: RTL and executable verification implemented; full graduation and verification closure are not claimed.** **Prerequisite:** [CPU3](../cpu03/README.md). **Next:** [CPU5](../cpu05/README.md). Follow the [source provenance](../../docs/sources.md) and [common assessment gates](../../docs/assessment.md).


## Work in this CPU folder

The [implementation contract](verification/contract.md) defines the supported machine; the [executed-scenario map](verification/tests.md) connects tests to the lesson; the [validation record](validation.md) separates measured results from remaining work.

| Folder | What to inspect |
|---|---|
| `rtl/` | The mechanisms introduced by this CPU |
| `tb/` | Independent SystemVerilog reference and executable tests |
| `verification/uvm/` | UVM sequences, passive monitors, scoreboards and coverage |
| `verification/` | Contract, scenario mapping and machine-readable evidence |

## The previous limitation

CPU3 executes programs efficiently but lacks a complete protected platform. The complete CPU4 graduation target includes firmware and an RTOS. The implemented baseline handles timer and device events, isolates less-trusted code, and allows a DMA engine to share memory. The hard problem changes from executing one instruction correctly to preserving consistent architectural state while independent agents act.

The chosen scope includes machine and user privilege, the required CSR operations, PMP, precise trap entry/return, a timer, interrupt aggregation, UART/GPIO, DMA, interconnect and defined reset behavior. A debug transport is a separate specified feature; debug wires alone do not imply RISC-V Debug Specification compliance.

The current [firmware demonstration](firmware/README.md) executes protected user code, precise traps, timer-driven WFI wakeup, UART output and DMA. It is bare-metal firmware; the RTOS graduation gate below remains open.

## State, control and a worked trap

Ordinary instructions change general-purpose state. CSR instructions and trap entry additionally change privilege and interrupt-control state. Treat these as architectural operations with explicit ordering. On a trap, capture the faulting or interrupted architectural position, select its cause, record required diagnostic information and redirect to the configured handler. The [privileged architecture](https://docs.riscv.org/reference/isa/v20250508/priv/priv-index.html) governs CSR and trap behavior.

Suppose user code executes a load from an allowed buffer, followed by a store into a protected control region. The load retires. The PMP check rejects the store before the device receives it. The handler observes the store's PC and cause; the protected location is unchanged. Returning from the handler must restore the specified privilege/interrupt state, not merely jump to a saved address.

Now assert a timer interrupt while a multicycle divide and an accepted memory transaction exist. Choose a precise instruction boundary. The interrupt need not arrive architecturally on the same cycle as the pin changes, but older work must have a defined fate and younger work must not leak effects across the boundary. Measure that delay instead of hiding it.

## Protection and shared ownership

PMP checks CPU physical accesses according to the selected rules; it does not automatically constrain an unrelated DMA bus master. Give DMA its own allowed-region policy or a platform firewall. Check the whole access range, including an access straddling a boundary. Permission checks must precede side-effecting transactions.

For a cached CPU and noncoherent DMA, specify how software or hardware maintains ownership. An initial exercise can use an uncached shared buffer. If cacheable buffers are allowed, define the maintenance contract explicitly; stale dirty CPU data can overwrite newer DMA data later.

A useful race experiment is CPU writes buffer, DMA copies buffer, CPU reads destination. Demonstrate the stale-data failure under an intentionally incorrect ownership sequence, then enforce the correct sequence. This teaches why bus arbitration and cache consistency solve different problems.

## Reset, interrupts and historical connection

Synchronize asynchronous input indications before using them in synchronous control, and preserve level/edge semantics through the interrupt controller. Define reset domains, outstanding-transaction handling and peripheral initialization. A reset that forgets an accepted write can create a duplicate write after restart.

Microcontroller integration places execution beside timers, interrupts and peripherals; protection turns that integration into an execution environment for distinct software roles. [Ibex's official documentation](https://ibex-core.readthedocs.io/en/latest/) is a useful inspectable SystemVerilog design reference. Its implementation choices are examples; the selected RISC-V specifications remain normative.

## Incremental SystemVerilog work

1. Implement the CSR file and trap controller with explicit read, write, set and clear semantics; gate changes at the correct architectural point.
2. Add PMP matching and priority, including locked regions and boundary tests for the chosen configuration.
3. Build a typed peripheral request/response bus, address decoder and deterministic error response for unmapped addresses.
4. Add timer, interrupt controller and UART model, then boot firmware that prints, sleeps and responds to timer interrupts.
5. Add DMA, arbitration and its protection contract. Integrate reset sequencing and observable error/status registers.

RTL, bus models, assertions and checkers remain SV. Firmware and RTOS images are external workloads whose build versions and memory maps must be recorded.

## Verification obligations

Test trap priorities, `mret`, illegal CSR access, privilege transitions, PMP boundaries, zero-length/overflowing DMA descriptors, unmapped MMIO, UART backpressure and interrupt storms. Verify that an MMIO request is executed once even if the bus is stalled for many cycles.

Assert that denied accesses cannot reach a side-effecting target; no uncommitted instruction changes privilege state; every accepted bus request receives exactly one matching completion; and arbitration satisfies the documented progress guarantee under its fairness assumptions. Inject reset while DMA, CPU and timer traffic are active. Keep permission checking and bus ownership assertions independent.

## Measurement, ablation and exit

Measure interrupt latency as a distribution, CPU slowdown under DMA, bus utilization and context-switch cost. Compare fixed-priority and round-robin arbitration under a saturated DMA stream. Explain the tradeoff between urgent-device latency and starvation risk.

Graduate when the platform boots its declared RTOS workload, isolation and concurrent-device tests pass, and the firmware-visible register map matches the RTL. Explain why PMP alone does not protect against DMA, why precise interrupts may wait, and how a dirty cache line can violate an apparently correct device workflow. CPU5 expands this protected platform into a virtual-memory application processor.

The [stage verification plan](verification.md) defines stable UVM scenario IDs, independent checking, coverage crosses, and assertion/formal obligations for the complete graduation target. Planned tests require explicit execution evidence before being reported as passed.
