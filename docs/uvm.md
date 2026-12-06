# Working with the UVM environments

Read [the methodology](verification.md) for the verification argument. CPU1 and CPU2 have implemented environments and recorded passing campaigns. Consult the [CPU1](validation.md) and [CPU2](cpu02-validation.md) validation reports for measured results and remaining coverage obligations. CPUs3–28 have planned suites.

## Source layout

| File | Responsibility |
|---|---|
| `verification/uvm/cpu01_uvm_if.sv`, `cpu02_uvm_if.sv` | Each core's DUT wires and protocol/stage assertions |
| `verification/uvm/cpu01_program_pkg.sv` | Shared RV32I stimulus instruction encoders |
| `verification/uvm/cpu01_uvm_pkg.sv`, `cpu02_uvm_pkg.sv` | Each core's items, driver, monitors, scoreboard, coverage and tests |
| `verification/uvm/cpu01_uvm_top.sv`, `cpu02_uvm_top.sv` | Each core's clock, DUT, virtual-interface registration and `run_test` |
| `tb/cpu01_ref_pkg.sv` | Shared independent architectural interpreter with its own decoder and byte memory |
| `rtl/cpu01_pkg.sv`, `rtl/cpu02_pkg.sv` | Architectural retirement type and CPU2 pipeline debug type, respectively |
| `tools/run-uvm.sh` | Seed selection, result capture, expected-failure policy |

The package keeps the initial course environment readable in one place. Split components into separate include files when a real reuse boundary emerges; a directory full of empty class shells teaches less than a complete small environment.

## CPU1 transaction flow

A `cpu01_case` contains a word image, memory delays, fault configuration, reset behavior, and a minimum checked-event requirement. The sequence randomizes supported fields and builds a legal instruction skeleton or a targeted fault program. A randomization failure is fatal.

The driver loads its memory, resets the core, publishes the case to the scoreboard, and services the ready/valid interface. The scoreboard loads a different memory inside the reference model. Completed bus transactions and retirement records arrive through separate analysis ports. The scoreboard checks architectural meaning and externally observed traffic. Coverage subscribers sample these observations independently of pass/fail comparison.

The passive bus monitor belongs to the agent even when the agent is passive. At the current top level an active agent is required to provide memory. A later SoC can reuse a passive monitor against an existing fabric, provided its interface and cancellation contract match.

CPU1 changes driver inputs on falling edges, observes bus transfers on rising edges and samples retirement after nonblocking updates. Its multicycle core permits one outstanding transaction on its unified port. These assumptions are part of the [CPU1 contract](../verification/cpu01-contract.md).

## CPU2 transaction flow and identity

CPU2 overlaps instructions and has separate instruction and data ports. Its environment adds two one-credit passive bus monitors and a pipeline monitor. The [CPU2 contract](../verification/cpu02-contract.md) defines transfers, stage identity, reset and cancellation.

At case start, the scoreboard runs the independent interpreter over the bounded program and configured faults to construct expected retirement and data-access queues. The reference does not use the DUT's forwarding or stage-control decisions. A separate immutable fetch image supplies instruction-response expectations. The memory driver has its own byte array; at completed-case boundaries every driver-memory byte is compared with the reference's final expected state.

The data monitor publishes a transaction **when a request is accepted**, before its response. The scoreboard compares address, direction, byte mask and store data with the next independently authorized architectural access. This catches a wrong-path store at acceptance, even if a later overwrite would hide it in final memory. Its response must discharge the same obligation with the expected data or error. Permission is not derived from the DUT's `store_authorized` debug signal.

The instruction monitor independently assigns an increasing ID to each accepted fetch and records its PC. The scoreboard associates the response with that owner and checks bytes against the immutable image. Every IF-to-ID admission must match an accepted, completed, undiscarded fetch's ID, PC and instruction word; a fetch error produces the contract's zero instruction word. Merely checking the data value is insufficient when several addresses contain identical instructions.

Pipeline observations maintain admitted and killed instruction-ID ledgers. Redirects and discarded fetches mark younger work invalid; retirement must match the next architectural event and an admitted, live ID with the correct PC. Retired IDs increase strictly. A terminal fault also kills admitted younger work. Speculative fetches can complete without retiring, but each still needs a valid request/response owner.

Both bus monitors process an **old response before a same-edge new request**. This frees the previous transaction's credit before allocating its replacement and prevents an old response from answering a new address. Both check accepted/responded/canceled accounting and zero outstanding work at completed-case boundaries.

### CPU2 sampling order

1. On the falling edge, the driver updates response valid/data/error inputs and initially deasserts request-ready.
2. It waits `#1` in the `1ns/1ps` environment before selecting request-ready, allowing response-dependent combinational request presentation to settle within the low clock phase.
3. Rising-edge passive monitors sample actual bus transfers and the pipeline state before the DUT's nonblocking updates.
4. The retirement monitor saves pre-edge `wb_fire` and `wb_seq`, waits `#1` after that rising edge, and pairs the registered retirement record with the saved WB ID.

This pairing matters when a new instruction replaces WB contents on the same edge. A future clocking-block implementation must preserve equivalent semantics and retest simultaneous events. Held-stage assertions preserve ID/EX/MEM instruction identity; EX operands may refresh from the correct older WB producer while the instruction is held.

## Reproduce a run

```sh
make uvm CPU=1 TEST=cpu01_random_test SEED=42
make uvm CPU=2 TEST=cpu02_hazard_test SEED=42
make uvm-regress CPU=2
make coverage CPU=2
make report CPU=2
```

`CPU=1` is the default. `make report CPU=2` requires the complete prerequisite campaign, including standalone runs and RTL mutations; run `make regress CPU=2` to produce those results. `make regress-all` executes CPU1 and CPU2 regressions serially.

| Artifact | CPU1 | CPU2 |
|---|---|---|
| Simulator | `build/uvm/cpu01_uvm` | `build/cpu02/uvm/cpu02_uvm` |
| Logs and generated summary | `build/results/` | `build/cpu02/results/` |
| Successful per-run coverage | `build/coverage/` | `build/cpu02/coverage/` |
| Merged database | `build/coverage-merged.dat` | `build/cpu02/coverage-merged.dat` |
| Annotated sources | `build/coverage-annotated/` | `build/cpu02/coverage-annotated/` |

The seed is passed through Verilator's runtime random-seed control. Constraint solving uses Z3 selected by `VERILATOR_SOLVER`.

Use a recorded seed with the same source and toolchain to reproduce a run. A code change can legitimately change the random stream because object construction and randomization ordering are part of the test. Record the generated operands/delays or preserve the old revision when minimizing a failure.

Build and run sidecars bind source inputs, simulator binary, runner scripts, logs and successful coverage databases by SHA-256. The runners, report and coverage merge reject stale or mixed identities. An existing executable without a build manifest requires a clean rebuild; do not create replacement metadata merely to bypass a mismatch. See [toolchain.md](toolchain.md) for the build lifecycle.

CPU2's positive classes are `cpu02_smoke_test`, `cpu02_random_test`, `cpu02_hazard_test`, `cpu02_redirect_test`, `cpu02_fault_test`, `cpu02_reset_test` and `cpu02_latency_test`. `uvm-regress` selects each at seeds1 and42. CPU1 retains its smoke/random/fault/reset/latency classes. Neither random class is an unrestricted arbitrary-program generator; CPU2's UVM random test is also not the paired-image metamorphic experiment specified by CPU02-V011, which the standalone suite supplies separately.

CPU2 runs two checker negatives. `cpu02_mutation_test` corrupts an observed register result and must produce `CPU02_DIFF`. `cpu02_fetch_identity_mutation_test` misreports the first fetch address by four bytes between identical NOPs and must produce `CPU02_FETCH_OWNER`. The runner requires the intended single fatal and excludes both databases from merged successful coverage. `make rtl-mutation CPU=2` separately builds isolated forwarding-priority and kill-versus-stall defects; those exercise DUT-error detection rather than monitor corruption.

The recorded CPU2 campaign passed all fourteen positive runs, completing 188 programs and comparing 8,304 retirements; both checker negatives were detected. Its positive databases hit 69 of 70 defined covergroup bins. `retire_cg.operation.auipc` remains open in UVM even though the standalone suite checks AUIPC. That result does not establish all planned functional crosses, formal properties or RTL code-coverage closure.

## Add a useful test

Start with the relevant `CPUxx-Vxxx` scenario in the stage specification. Decide what observable failure would violate it. Write the independent check before increasing random traffic. Add directed stimulus that reaches the corner, then randomize the surrounding timing and competing events.

For example, a byte-forwarding test should specify which older store supplies each byte. Checking only the final loaded word can miss an illegal younger source when values happen to match. Vary each source byte distinctly, delay addresses and data independently, and combine overlap with a squash.

For a reset test, state which domain resets, which work is canceled, which work survives, and how stale responses are identified. Count accepted, completed, and canceled work. Do not merely reset the expected queue and hope late traffic disappears.

## Extend to another CPU

Create that core's synthesizable top, trace adapter, bus agents and independent semantic extensions. Reuse architectural checks when their contract is unchanged and add the new stage's microarchitectural monitors. Retain both CPU1 and CPU2 regressions as later stages grow. CPUs3–28 specifications are work to implement, not empty runnable pass tests.

For superscalar retirement, sort valid lanes by architectural order and detect duplicate/missing events before stepping the reference. For SMT, allocate a reference context per hart and preserve shared-memory semantics through a separate ordering checker. For vector retirement, define how multi-element effects are serialized for comparison before implementing the monitor.

A future CSR register model should include access types and side effects from the specification; a future coherence agent should model legal response ordering independently from the implementation. Neither is present in CPU1 or CPU2 merely because the UVM library contains base classes capable of supporting it.

## Capability and build decisions

The flow uses the official UVM2020.3.2 release with `UVM_NO_DPI`. The authored test environment needs no custom C/C++ harness or DPI reference model. Verilator's generated C++ and the solver are build/runtime tools. The library emits `NO_DPI_USED` and `NO_VISIT_CHECK` notices because DPI and regex-based component-name checking are disabled; those two warning IDs are explicitly allowed. Unexpected UVM warnings fail normal runs.

The default generated-code build uses small compilation groups and two compiler jobs, with optimization reduced for UVM build memory. `JOBS=1` further reduces concurrent compiler memory. The fast RTL regression retains strict `-Wall`; the full UVM compilation suppresses library lint/style warnings. A dedicated RTL lint target prevents that library policy from hiding synthesizable-core warnings.

The framework deliberately uses a documented subset of supported UVM/SV features. It does not claim complete simulator-independent UVM or SystemVerilog compliance. Changes to assertions, functional coverage, factory behavior, or randomization should include a small executable check of the exact feature before being used as a new gate.
