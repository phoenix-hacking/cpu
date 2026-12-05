# Working with the UVM environment

Read [the methodology](verification.md) for the verification argument. This page explains how to navigate and extend the implementation.

## Source layout

| File | Responsibility |
|---|---|
| `verification/uvm/cpu01_uvm_if.sv` | DUT wires and protocol assertions |
| `verification/uvm/cpu01_program_pkg.sv` | Stimulus instruction encoders |
| `verification/uvm/cpu01_uvm_pkg.sv` | Sequence items, driver, monitors, scoreboard, coverage, tests |
| `verification/uvm/cpu01_uvm_top.sv` | Clock, DUT, virtual-interface registration, `run_test` |
| `tb/cpu01_ref_pkg.sv` | Independent architectural reference interpreter |
| `tools/run-uvm.sh` | Seed selection, result capture, expected-failure policy |

The package keeps the initial course environment readable in one place. Split components into separate include files when a real reuse boundary emerges; a directory full of empty class shells teaches less than a complete small environment.

## Transaction flow

A `cpu01_case` contains a word image, memory delays, fault configuration, reset behavior, and a minimum checked-event requirement. The sequence randomizes supported fields and builds a legal instruction skeleton or a targeted fault program. A randomization failure is fatal.

The driver loads its memory, resets the core, publishes the case to the scoreboard, and services the ready/valid interface. The scoreboard loads a different memory inside the reference model. Completed bus transactions and retirement records arrive through separate analysis ports. The scoreboard checks architectural meaning and externally observed traffic. Coverage subscribers sample these observations independently of pass/fail comparison.

The passive bus monitor belongs to the agent even when the agent is passive. At the current top level an active agent is required to provide memory. A later SoC can reuse a passive monitor against an existing fabric, provided its interface and cancellation contract match.

## Reproduce a run

```sh
make uvm TEST=cpu01_random_test SEED=42
make uvm-regress
make coverage
```

Logs are under `build/results/`, individual coverage databases under `build/coverage/`, the merged database at `build/coverage-merged.dat`, and annotated sources under `build/coverage-annotated/`. The seed is passed through Verilator's runtime random-seed control. Constraint solving uses Z3 selected by `VERILATOR_SOLVER`.

Use a recorded seed with the same source and toolchain to reproduce a run. A code change can legitimately change the random stream because object construction and randomization ordering are part of the test. Record the generated operands/delays or preserve the old revision when minimizing a failure.

## Add a useful test

Start with the relevant `CPUxx-Vxxx` scenario in the stage specification. Decide what observable failure would violate it. Write the independent check before increasing random traffic. Add directed stimulus that reaches the corner, then randomize the surrounding timing and competing events.

For example, a byte-forwarding test should specify which older store supplies each byte. Checking only the final loaded word can miss an illegal younger source when values happen to match. Vary each source byte distinctly, delay addresses and data independently, and combine overlap with a squash.

For a reset test, state which domain resets, which work is canceled, which work survives, and how stale responses are identified. Count accepted, completed, and canceled work. Do not merely reset the expected queue and hope late traffic disappears.

## Extend to another CPU

Create that core's synthesizable top, trace adapter, bus agents, and independent semantic extensions. Reuse architectural checks when their contract is unchanged, and add the new stage's microarchitectural monitors. Keep the CPU1 regression intact so later work cannot quietly break the teaching baseline.

For superscalar retirement, sort valid lanes by architectural order and detect duplicate/missing events before stepping the reference. For SMT, allocate a reference context per hart and preserve shared-memory semantics through a separate ordering checker. For vector retirement, define how multi-element effects are serialized for comparison before implementing the monitor.

A future CSR register model should include access types and side effects from the specification; a future coherence agent should model legal response ordering independently from the implementation. Neither is present merely because the UVM library contains base classes capable of supporting it.

## Capability and build decisions

The flow uses the official UVM2020.3.2 release with `UVM_NO_DPI`. The authored test environment needs no custom C/C++ harness or DPI reference model. Verilator's generated C++ and the solver are build/runtime tools. The library emits `NO_DPI_USED` and `NO_VISIT_CHECK` notices because DPI and regex-based component-name checking are disabled; those two warning IDs are explicitly allowed. Unexpected UVM warnings fail normal runs.

The default generated-code build uses small compilation groups and two compiler jobs, with optimization reduced for UVM build memory. `JOBS=1` further reduces concurrent compiler memory. The fast RTL regression retains strict `-Wall`; the full UVM compilation suppresses library lint/style warnings. A dedicated RTL lint target prevents that library policy from hiding synthesizable-core warnings.

The framework deliberately uses a documented subset of supported UVM/SV features. It does not claim complete simulator-independent UVM or SystemVerilog compliance. Changes to assertions, functional coverage, factory behavior, or randomization should include a small executable check of the exact feature before being used as a new gate.
