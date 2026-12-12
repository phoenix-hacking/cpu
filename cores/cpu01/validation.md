# CPU1 validation record

> This record describes the earlier implementation. See [independent builds and verification](../../docs/standalone.md) for the current source sets and reruns.

## Current verification refresh — 2026-12-10

The complete current canonical regression passes: four standalone timing/seed
runs, ten positive UVM runs and both exact checker-negative experiments. The
fresh [summary](verification/evidence/summary.json) records **121/121 defined
ordinary UVM covergroup bins**, **192 completed UVM programs** and **17,200 UVM
retirement comparisons**. The four standalone runs retain **19,014 retirement
comparisons** and all 40 base-operation categories. The former 68-bin total in
the historical record below predates the added reset phase/duration coverage.

The [reset matrix](verification/evidence/reset-matrix.json) now validates all
**34 legal phase/duration cells** in both canonical seeds: seventeen public
interface boundaries crossed with one- and four-cycle reset duration. Across
both seeds, the driver and independent architectural scoreboard check **136
pre/post-reset epochs**, **4,216 zero-GPR observations** and **4,216 distinct
dirty-GPR writes**. Every epoch reads all nonzero architectural registers before
overwriting them. The extractor verifies the actual pending-owner and request/
response-collision fields, complete masks, and current build/run provenance.

`CPU01-V012` is checked for the documented joint core/endpoint reset contract.
`CPU01-G003` is checked after both the corrupted-load and duplicated-retirement
experiments fail at their exact required checker identifiers against the same
passing source-bound binary. Negative-run coverage is discarded. These are
specific closed obligations; full-stage interaction, formal, certification and
physical qualification are not inferred from the ordinary-bin count.

```sh
make regress coverage report CPU=1 JOBS=1
python3 cores/cpu01/verification/report-reset-matrix.py --close-requirement
python3 tools/report-checker-negatives.py --cpu 1 --close-gate
```

## Historical development baseline — 2026-12-05

This records measured CPU1 results from 2026-12-05. The [machine-readable evidence](verification/evidence/summary.json) contains source hashes, test identities, counts, and log hashes. The [GitHub workflow](../../.github/workflows/verify.yml) reproduces the regression and preserves its logs and coverage. A workflow definition is not itself evidence of a successful remote run; inspect the actual run for that revision.

CPU2 now has its own [validation report](../cpu02/validation.md) and [machine-readable evidence](../cpu02/verification/evidence/summary.json). The historical CPU1 measurements below remain a separate record. Commands without a `CPU` argument select CPU1; the explicit contemporary form is `CPU=1`.

## Toolchain and commands

The project-local bootstrap was executed successfully with Verilator5.054, Z34.15.4, and official Accellera UVM2020.3.2. RTL and the fast bench compile with `-Wall`; UVM uses the documented library warning policy and a separate strict RTL lint pass.

```sh
make bootstrap
make fast-regress
make uvm-regress
make coverage
make curriculum-check
```

The UVM generated-code build initially exceeded the development runner's memory limit with four large optimized compilation groups. The checked-in build uses smaller groups, two jobs, and `-O0` for the UVM generated model. That build completed successfully. No design check was disabled to resolve the build-memory issue.

## Standalone SystemVerilog regression

| Configuration | Scenarios | Compared retirement events | Base operations | Illegal encodings |
|---|---:|---:|---:|---:|
| Seed1, default memory delays | 31 | 4,750 | 40/40 | 13 |
| Seed42, default memory delays | 31 | 4,752 | 40/40 | 13 |
| Seed1, no stalls | 31 | 4,750 | 40/40 | 13 |
| Seed20261205, maximum delay31 | 31 | 4,762 | 40/40 | 13 |

Together these runs compare **19,014 retirement events**. The same 31 named/parameterized scenarios run under each configuration; this is 124 scenario executions, not 124 independently designed scenarios. `NO_STALLS` disables inserted stalls; the configured default delay parameter remains printed as5 but is not used for those insertions.

The suite includes register/immediate corner matrices, branch/jump/call/return flow, little-endian byte/halfword behavior, seeded mixed streams, illegal encodings, misalignment, bus errors, and reset of an outstanding fetch. The reference model independently decodes instructions and maintains byte memory. It compares complete retirement records and final memory effects.

An isolated DUT mutation changing arithmetic right shift to logical right shift was rejected at retirement event426 (PC0x6a8). The mutant was built separately; production RTL was unchanged. The routinely executable UVM mutation below tests a different boundary.

## UVM campaign

Each positive test ran at seeds1 and42.

| Test | Completed programs per seed | Compared retirements per seed | Purpose |
|---|---:|---:|---|
| `cpu01_smoke_test` | 2 | 94 | Basic environment/architectural integration |
| `cpu01_random_test` | 40 | 1,880 | Random operands and memory timing |
| `cpu01_fault_test` | 16 | 66 | Illegal, alignment, fetch/data faults and ECALL |
| `cpu01_reset_test` | 12 | 564 | Reset/cancel a pending fetch, then restart |
| `cpu01_latency_test` | 4 | 188 | Extended request/response delays |

The ten positive runs complete **148 programs** and compare **5,584 retirement events**. Each reports zero UVM errors and zero UVM fatals. The two documented no-DPI library warning IDs are allowed; unexpected warnings are rejected by the runner.

`cpu01_mutation_test`, seed1, corrupts the first observed register result. The scoreboard rejects it with `CPU01_DIFF`; the UVM report contains exactly one fatal and no completed-program summary. UVM's `$finish` action returns process status zero in this tool configuration, so the runner validates the report explicitly. It always removes the mutation's coverage database.

The reviewed scoreboard checks instruction fetches against independent PC/instruction memory, data transactions against independently computed effects, and access faults against address/direction/error expectations. The passive monitor checks transaction conservation and zero outstanding work at completed-case boundaries. Reset cancellation is counted explicitly. The reset test currently targets a pending instruction request; full controller-phase reset coverage in the graduation plan remains additional work.

## Coverage and its limits

Ten successful UVM databases merge and annotate successfully. The merge reports **68/68 defined covergroup bins hit**. Those bins are the covergroups currently implemented in this UVM environment, not the entire ISA or every bin requested by the graduation plan.

The same merge includes UVM library, testbench, reference-model, and RTL code. Its aggregate line/branch/toggle percentages are therefore not meaningful as a standalone DUT coverage score. Review annotated DUT files separately. No claim of complete RTL coverage closure is made.

## Traceability to CPU1 requirements

| Requirements | Executable evidence | Remaining qualification |
|---|---|---|
| CPU01-V001–V004 | ALU/immediate matrices, control-flow programs, misaligned jump cases; independent retirement model | Every planned cross and alias combination is not separately closed |
| CPU01-V005–V006 | Byte/half/word load/store lanes, sign extension, independent final memory; UVM bus checks | Extend size/lane/error/timing interaction bins as the plan requires |
| CPU01-V007 | `x0` semantics and assertions, destination-zero operations | Complete role/error cross remains a graduation requirement |
| CPU01-V008 | 13 illegal/unsupported encodings, ECALL and EBREAK | Not an exhaustive enumeration of all32-bit illegal instruction words |
| CPU01-V009 | Separate request/response delays, long waits, stability assertions, transaction accounting | Formal liveness is not proven; fairness assumptions belong to a future formal run |
| CPU01-V010 | Fetch/load/store access faults and misalignment; address-specific UVM faults after safe accesses | Full fault/width/boundary cross is not claimed closed |
| CPU01-V011 | FENCE execution and unsupported-extension distinction | Wider concurrency ordering belongs to later architectures |
| CPU01-V012 | Standalone pending-fetch reset and UVM reset epochs/cancellation | Every controller phase and response-coincidence bin remains open |

These requirements have partial executable evidence, not automatic full graduation closure. The static suite index marks all stages' closure as unclaimed.

## Boundaries of the result

CPU1 uses a terminal teaching execution environment. Privileged CSRs, interrupts, M/C/F/D/V extensions, caches, MMU, SMP and Linux are later curriculum work. No ISA certification, formal proof, four-state X-propagation study, CDC/RDC analysis, synthesis/PPA result, FPGA result, or silicon result is asserted here.

CPU2 implements an overlapping RV32I pipeline with separate instruction/data interfaces and executable verification. Its measured results and remaining obligations belong to [the CPU2 validation record](../cpu02/validation.md). Each later CPU keeps its current implementation and qualification status in its own folder; this historical baseline does not determine later-stage completion.
