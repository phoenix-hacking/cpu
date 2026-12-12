# Independent CPU builds

CPU1–14 each own a complete set of SystemVerilog sources. A stage retains the names of useful building blocks from earlier lessons, so a diff of two corresponding files shows the actual design change. A later stage never instantiates an earlier CPU top. Compile one stage per work library since many local packages intentionally retain their original names.

## From a detached directory

After [tool installation](toolchain.md), run the following from the repository root. The copy has no access to the repository's source lists through relative paths.

```sh
export VERILATOR="$PWD/.tools/python/verilator/bin/verilator"
export VERILATOR_SOLVER="$PWD/.tools/python/bin/z3 --in"
export UVM_HOME="$PWD/.tools/uvm"
work=$(mktemp -d)
cp -R cores/cpu14 "$work/cpu14"
cd "$work/cpu14"
make local-lint local-hardware
make local-fast SEED=1
make local-uvm SEED=42
```

Use any of the first fourteen folders. The local targets require the toolchain and Make. The root targets also use Python to schedule runs, validate observations and compare coverage. `local-uvm` executes one positive test. Set `TEST` to a stage-specific test name when needed. Full suites include deliberate failures and must run through a checker.

| Input | Meaning |
|---|---|
| `rtl.f` | Ordered design files only, relative to this directory |
| `tops.mk` | RTL, fast simulation and UVM top names, plus the default test |
| `fast.f` | Self-checking SystemVerilog run |
| `uvm.f` | Native stage environment |
| `fullcore-uvm.f` | CPU14 additional six-lane architectural environment |
| `width-uvm.f` | CPU14 separate external-input width supplement |

Use `+define+CPU_STANDALONE` for verification builds from this directory. It selects local includes and vector paths. Define `SYNTHESIS` only in the hardware build. The RTL consumes no UVM packages.

## From the repository root

```sh
make flat-check
make hardware-check CPU=12
make queue-check CPU=14
make boundary CPU=12
make byte-memory control-check CPU=1
make hardware-boundary CPU=14
make csr-mutation CPU=11
make isolated-uvm CPU=12 JOBS=2 UVM_WORKERS=2
make isolated-fullcore-uvm CPU=14 JOBS=2 UVM_WORKERS=2
make regress CPU=12
```

The isolation check compares ordered lists to the root contracts, rejects missing inputs and path escapes, and checks earlier CPU top names in RTL. The isolated UVM runner creates a fresh working directory, copies the selected inputs and calls Verilator with assertions and user coverage. It checks positive completion, expected checker failures and ordinary coverage bins. Only positive runs contribute coverage. Keep the per-run logs, coverage databases and summary under `build/cpuNN/isolated/` for inspection. Use one compiler job at a time on a memory-constrained machine. Large full-core runs can take hours.

CPU14 has two distinct environments. Its native UVM campaign checks the six-wide backend. The additional whole-core environment runs the architectural scenarios across centralized, banked, clustered and steered profiles. The verification-only wrapper keeps the names `cpu13_uvm_top` and [`cpu13_core`](../cores/cpu14/verification/inherited/adapters/cpu13_core.sv) for compatibility with existing stimulus. This local adapter instantiates `cpu14_qualified_core`. Neither wrapper appears in `rtl.f`. The verification-only SMP harness also uses the local adapter. The saved earlier contract is input data for the checker. It supplies no RTL. The full-core runner validates the observed profile and six-lane width.

The full-core target first runs the 1,720 architectural outcomes. It also builds the [width supplement](../cores/cpu14/verification/inherited/width/README.md) under a separate top. The supplement varies public retirement controls with two seeds per profile. Each positive run compares exactly 196 retirement events. Each profile also has two checker negatives. The checker keeps both campaigns' counters, requires identical bin names, and sums only positive hits within each profile. A compressed retirement in lane six must be seen in the width test itself.

The runner verifies the number of positive and negative tests in each profile and rejects duplicate commands. A positive database must contain the same bin inventory as the other positives in its profile. CPU1–2 must reconcile accepted bus requests with responses and reset cancellations. CPU3–4 must account for cache installations, and CPU4 must check privileged state at every comparison.

## Hardware checks

The regular lint target checks the assertion-enabled sources with strict warnings. The hardware target also elaborates the `SYNTHESIS` view and checks for simulation-only constructs or unexpected loop forms. It allows unused signals and parameters in that view because verification taps can lose their consumers. All RTL instruction, operand and queue widths are finite. Fixed loops still describe replicated hardware. A count of loops cannot establish area, clock frequency or memory inference.

* CPU10–14 advance the retirement queue with a sum and a single conditional subtraction. For a queue of depth D, the head is below D and retirement advances by at most D, so the sum is below 2D.
  The `queue-check` target elaborates each preprocessed `age_slot` function in a constant-expression test and compares all head and advance pairs at depths 1 through 32 with mathematical modulo. It includes a deliberately wrong strict comparison as a negative control. This tests the index calculation in isolation, including depths outside some full-core configurations.
* CPU12–14 reset validity on instruction words. The single-array clean data cache in CPU12, CPU13 and the earlier CPU14 configurations resets only valid bits. The qualified CPU14 banked data array still clears complete lines. A first instruction fill initializes the authorization mask. A clean data fill supplies both address and data. An invalid entry cannot qualify as a hit.
* The IRQ path chooses eligible machine-targeted interrupts before delegated supervisor interrupts. Writes through the supervisor pending alias preserve a hidden, nondelegated software pending bit. CSR set and clear operations use the stored external-interrupt bit for modification and include the external signal in the read result.

## Boundary regression

| Stage | Checked behavior |
|---|---|
| CPU1–3 | Sequential PC and jump wrap at the top of RV32 address space, with two memory delay schedules |
| CPU3 | Split instruction at the wrap, including a fault on the second half |
| CPU4 | PMP boundary and lock matrix |
| CPU5–14 | CSR aliasing, external pending and interrupt priority, plus actual fetched instructions and precise retirement |
| CPU6 | Both harts, both dirty writeback beats, injected errors and retry at three delay settings |
| CPU8–14 | Stalled retirement with delayed memory responses |

CPU1's `byte-memory` and `control-check` targets run the additional load, store, jump and fault matrices. To regenerate their tracked records, start with `make fast-regress uvm-regress CPU=1`, then run each of `cores/cpu01/verification/byte-memory.py` and `cores/cpu01/verification/control-matrix.py` with Python, `--update` and `--verilator "$PWD/.tools/python/verilator/bin/verilator"`. The control review validates the ten positive canonical UVM coverage databases and combines RTL points with the control cases. Use `python3 tools/coverage-audit.py --cpu 1 --validate-evidence` to check the current source and run records.

The cache scoreboard initializes its counters once at campaign start so they span both DUT resets. The direct CSR tests use an architectural model. The instruction-path tests also check fixed, independently specified expectations. They observe all retirement lanes and require exact instruction and case counts.

## Store ordering and fault injection

An accepted byte store invalidates a cache line before it can issue to lower memory. When an earlier response is stalled, the store keeps the next lower request slot. The regression holds the earlier response for one and eight cycles. For each hold it requires one write, two reads, preserved neighboring bytes, and a later correct hit. The original CPU11–13 cache failed the order check. The correction also applies to the earlier CPU14 configuration. The qualified CPU14 banked cache already had this ordering rule.

The CSR mutation target compiles a temporary copy of the selected unit. It first demands the unchanged positive count. It then injects loss of a hidden supervisor pending bit, external interrupt latching, and reversed interrupt destination priority separately. The expected checker name, failure site and exit code must match. An unrelated simulator failure fails the target.

## Evidence scope

The [standalone verification report](../verification/standalone/README.md) links the run and coverage ledgers, individual requirement lists and source digests.

The original [qualification records](https://github.com/phoenix-hacking/cpu/tree/b64d6ae5ab20c12dcd6955838c483800170dd9df) refer to earlier file trees. Their formal results and coverage hashes cannot be transferred to this revision. The isolated suite measures functional covergroups. The canonical regression and qualification targets retain their additional code coverage, mutation, matrix and formal obligations. None of these finite checks provides physical signoff. Memory implementation, multiport resource costs, reset distribution, timing, CDC/RDC, four-state simulation and physical verification remain separate work.
