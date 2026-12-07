# Reproducible simulation toolchain

## Pinned baseline

| Component | Version/source | Purpose |
|---|---|---|
| Verilator | 5.054, upstream tag `v5.054`, commit `bbb60a403932a9f695cb6ff001ceb73de6ad9234` | Compile SystemVerilog, assertions, coverage, timing, UVM |
| Linux wheel | `verilator-dspsim==5.54.0` | Prebuilt Linux x86_64 distribution used by bootstrap |
| UVM | Accellera IEEE 1800.2 reference implementation 2020.3.2 | Class library |
| Z3 | `z3-solver==4.15.4.0`, executable reports 4.15.4 | Constraint solving |
| Python | 3.12+ with pip | Install pinned tool packages; no CPU behavioral model |
| C++ compiler | Coroutine-capable GCC/Clang | Compile Verilator-generated simulation code |

The Verilator wheel is a **third-party distribution**, not an official Veripool binary release. Its [maintainer page](https://pypi.org/project/verilator-dspsim/5.54.0/) describes its provenance. [Upstream installation instructions](https://verilator.org/guide/latest/install.html) provide the alternative source build. UVM is downloaded from [Accellera's release page](https://accellera.org/downloads/standards/uvm), not a moving GitHub branch.

## Bootstrap

```sh
make bootstrap
make test CPU=1 SEED=1
make regress-all
```

`CPU=1` is the default. `make regress-all` runs the CPU1–CPU12 campaigns serially; it can take substantially longer than one standalone test. CPU11 and CPU12 are [recovered implementation checkpoints with open graduation requirements](cpu11-cpu12-publication.md). CPUs13–28 have specifications but no executable targets; inspect one with `make plan CPU=N`. Selecting a planned CPU for a build fails explicitly.

Each CPU keeps its authored RTL, testbench, UVM environment, contract, and evidence in `cores/cpuNN/`. The genuinely shared RV32I decoder and ALU are in `shared/rtl/`. Build dependencies remain explicit: CPU2 reuses CPU1's architectural model, and CPU4 reuses CPU3's cached pipeline and architectural base. Keeping files in a CPU folder does not require duplicating a common mechanism.

`tools/bootstrap.sh` installs into `.tools/`, checks platform and Python prerequisites, and verifies downloaded content. The prebuilt wheels require glibc-compatible x86_64 Linux (manylinux), not musl-based distributions. `tools/requirements-linux-x86_64.txt` pins wheel hashes. The UVM archive's SHA256 is:

```text
4664ac015f23c72106dd785906aa874d70932ea63f74b85de1e32fa5339c15eb
```

It needs network access to PyPI and Accellera. Compilers and Make remain host prerequisites. The environment used to develop this repository had neither a suitable packaged Verilator nor all upstream source-build prerequisites, so the pinned prebuilt route makes the measured setup reproducible without changing the host package manager.

## Use an existing installation

```sh
make regress CPU=2 \
  VERILATOR=/absolute/path/to/verilator \
  UVM_HOME=/absolute/path/to/uvm-2020.3.2 \
  VERILATOR_SOLVER='/absolute/path/to/z3 --in'
```

`UVM_HOME` is the directory containing `src/uvm_pkg.sv`. `VERILATOR_COVERAGE` can be overridden if the coverage executable is not beside Verilator. Pin the same versions for evidence comparisons. A different platform or compiler is an additional tested configuration only after its results are recorded.

## Commands and output paths

```sh
make test CPU=2 SEED=1
make uvm CPU=2 TEST=cpu02_hazard_test SEED=42
make unit-test CPU=3
make uvm CPU=3 TEST=cpu03_selfmod_test SEED=42
make unit-test CPU=4
make soc-test CPU=4 SEED=37 MAX_DELAY=31
make regress CPU=4
make coverage CPU=4
make report CPU=4
```

The targets have separate responsibilities:

| Target | Meaning |
| --- | --- |
| `test CPU=N SEED=S` | Strict RTL lint, a source-bound standalone build, and one checked seeded run. |
| `fast-regress CPU=N` | Standalone seeds 1 and 42, seed 1 without background stalls, and seed 20261205 with maximum delay 31. |
| `unit-test CPU=3` / `CPU=4` | CPU3 compressed/M/cache units or CPU4 CSR/PMP/peripheral/fabric units. |
| `soc-test CPU=4 SEED=S MAX_DELAY=D` | One run of the protected firmware through the connected SoC. |
| `soc-regress CPU=4` | SoC configurations `(seed, maximum delay) = (1,7), (37,31), (257,0)`. |
| `uvm-regress CPU=N` | Selected positive classes at seeds 1 and 42, then the selected checker negatives. |
| `rtl-mutation CPU=2` | Isolated actual RTL mutations; the other cores' checker negatives do not masquerade as this experiment. |
| `regress CPU=N` | All required tiers for the chosen CPU and curriculum checks; CPU3 adds units, CPU4 adds units and SoC, and CPU2 adds RTL mutations. |
| `coverage CPU=N` | Validate and merge successful UVM databases, excluding intentional failures, then annotate source. |
| `report CPU=N` | Validate already completed prerequisites and produce `summary.json`; it does not run missing tests. |

The selected UVM test defaults to that CPU's smoke test. See [verification.md](verification.md) for acceptance rules and the validation records for [CPU1](../cores/cpu01/validation.md), [CPU2](../cores/cpu02/validation.md), [CPU3](../cores/cpu03/validation.md), and [CPU4](../cores/cpu04/validation.md).

| Output | CPU1 | CPU2–CPU12 (`cpuNN`) |
|---|---|---|
| Standalone binary | `build/fast/cpu01_tb` | `build/cpuNN/fast/cpuNN_tb` for CPU2–CPU4; `build/cpuNN/fast/cpuNN_fast` for CPU5–CPU12 |
| UVM binary | `build/uvm/cpu01_uvm` | `build/cpuNN/uvm/cpuNN_uvm` |
| Logs and `summary.json` | `build/results/` | `build/cpuNN/results/` |
| Per-run coverage | `build/coverage/` | `build/cpuNN/coverage/` |
| Merged coverage | `build/coverage-merged.dat` | `build/cpuNN/coverage-merged.dat` |
| Annotated sources | `build/coverage-annotated/` | `build/cpuNN/coverage-annotated/` |
| Standalone waveform (CPU1–CPU4) | `build/cpu01.vcd` | `build/cpuNN/cpuNN.vcd` for CPU2–CPU4 |

CPU3/CPU4 unit binaries are `build/cpuNN/unit/cpuNN_unit_tb`. The CPU4 SoC binary is `build/cpu04/soc/cpu04_soc_tb`. Published evidence snapshots live beside each CPU at `cores/cpuNN/verification/evidence/summary.json`; generated working results remain under `build/`.

CPU4's canonical SoC campaign uses `cores/cpu04/firmware/protected_demo.hex`, its assembly listing, manifest, and image-construction utility. The runner rejects a `+FIRMWARE` override because an unrelated image would not match that provenance. A custom firmware experiment needs its own declared workload identity and result record; changing the plusarg alone cannot turn it into the canonical campaign.

## CPU5–CPU12 manifest-driven targets

Each advanced CPU declares ordered sources, asset dependencies, exact commands, minimum checked work and negative fatal IDs in `cores/cpuNN/verification/sources.json`. `tools/advanced.py` uses the same evidence hooks as CPU1–CPU4. It adds `arch-test`, `fp-test` and `l2-test` for CPU5; `unit-test CPU=5` runs all three. CPU5's `soc-regress` executes supervisor firmware at the three standard timing configurations. CPU6/CPU7 have their own protocol/predictor unit campaigns and full-core programs. CPU8–CPU10 add `inherited-test`, `smp-test` and `execution-test`; their `unit-test` targets include the scheduler/renaming configurations and iterative execution checks. Each stage selects its own UVM test classes and top, with shared components and source dependencies listed explicitly.

CPU11 and CPU12 also use these manifest-driven commands. Their recovered
manifests include memory-speculation, cache, frontend, and coherent integration
campaigns; consult the [CPU11](../cores/cpu11/verification/tests.md) and
[CPU12](../cores/cpu12/verification/tests.md) test maps for the declared tiers.
Successful execution does not close their remaining graduation requirements.

```sh
make unit-test CPU=5
make soc-regress CPU=5
make uvm CPU=6 TEST=cpu06_coherence_test SEED=42
make uvm CPU=7 TEST=cpu07_prediction_test SEED=42
make regress CPU=7
make coverage CPU=7
make report CPU=7
```

Advanced builds remove reproducible generated C++/objects/PCH after a successful stamped build, retaining executable and provenance. Set `KEEP_GENERATED=1` for simulator debugging. `CPU_BUILD_TMPDIR=/path/to/temporary/storage` places compilation intermediates there, then restores the compact executable and stamps to their normal `build/cpuNN/tier/` paths. The default needs no extra configuration. Run large UVM builds sequentially on memory-constrained machines; tmpfs uses RAM as well as filesystem capacity.

The committed FP golden corpus has separate pinned Berkeley TestFloat/SoftFloat provenance. Its C generators are optional development-time tools and are not runtime simulation dependencies. CPU5's assembly image and DTB are external workload inputs; authored processors, active SV stimulus, independent models and UVM components remain SystemVerilog.

## Build resources and traces

The default `JOBS=2` keeps compiler concurrency modest. UVM generates substantially more C++ than the small CPU alone. The Makefile bounds generated compilation groups and compiles them at `-O0` to reduce memory demand. A larger machine can increase `JOBS`; a smaller machine can use `JOBS=1`. Budget several GiB of free disk per UVM build for generated sources, objects and logs, with additional space for waveforms and isolated mutation builds.

CPU1–CPU4 standalone benches accept `+VCD` to write the waveform listed above. CPU5–CPU12 default campaigns use checked transaction logs; waveform experiments require explicit dump instrumentation and a trace-enabled build. VCD avoids an additional FST compression-library dependency in the baseline. Keep waveforms disabled for normal regressions unless debugging; logging and coverage remain enabled through their respective targets.

Changing a tool binary or its flags is not itself a source dependency tracked by every generated Makefile. Run `make clean` when changing toolchain versions or switching major coverage/trace/build options, then rebuild. This removes the entire `build/` tree, including all cores' results, so preserve evidence you need before cleaning. The CI job starts from a clean checkout.

## Build and run provenance

The Makefile calls `tools/evidence.py begin-build` before compiling and `finish-build` afterward. Input snapshots are checked for changes before the executable's SHA-256 is recorded in its `.build.json` sidecar. Normal runners validate that build and bind each accepted result to the binary, source inputs, runner scripts, command, log and coverage hashes in a `.run.json` sidecar. Reports and coverage merging reject missing, stale or mixed identities.

An executable created before these hooks, or lacking its manifest, must be rebuilt with the normal targets. Do not manufacture a sidecar to make an unexplained binary acceptable. Historical development records can retain their original paths and circumstances, but they cannot substitute for a fresh current-source run. Moving source into per-CPU folders changes its build identity even when the text is unchanged. The CPU3/CPU4 validation pages therefore distinguish exploratory baseline observations from canonical results produced after the folder migration.

CPU4's SoC build also snapshots the firmware assembly, generated image, manifest, and construction utility. Unit and SoC runners validate their own non-vacuity summaries before recording a passing sidecar; they are not accepted merely because the simulator exited successfully. CI uses the same before/after build hooks. These records support reproducibility; they are not a cryptographic attestation of compiler behavior or a substitute for the checks themselves.

## Limits

The authored CPUs, bus models, architectural oracles, UVM classes, and assertions are SystemVerilog. Assembly firmware and Python construction/build/report utilities support execution and reproducibility; they do not replace a CPU with a software behavioral implementation. Verilator necessarily generates C++ for simulation, and the pinned solver services constrained randomization.

Recent Verilator releases substantially expanded UVM, constrained randomization, and covergroup support; consult the [upstream revision history](https://verilator.org/guide/latest/changes.html) and [UVM tracking issue](https://github.com/verilator/verilator/issues/1538) for feature-specific limitations. This flow verifies the subset actually exercised by this repository. It is not evidence that every UVM feature, assertion construct, four-state behavior, or other simulator workflow is supported. Formal, CDC/RDC, physical UART/PHY, synthesis/PPA, FPGA, and silicon results require additional tools and separately recorded evidence.
