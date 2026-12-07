# Reproducible simulation toolchain

## Pinned baseline

| Component | Version/source | Purpose |
|---|---|---|
| Verilator | 5.054, upstream tag `v5.054`, commit `bbb60a403932a9f695cb6ff001ceb73de6ad9234` | Compile SystemVerilog, assertions, coverage, timing, UVM |
| Linux wheel | `verilator-dspsim==5.54.0` | Prebuilt Linux x86_64 distribution used by bootstrap |
| UVM | Accellera IEEE 1800.2 reference implementation 2020.3.2 | Class library |
| Z3 | `z3-solver==4.15.4.0`, executable reports 4.15.4 | Constraint solving |
| Python | 3.12+ with pip | Install pinned tool packages; no CPU behavioral model |
| C++ compiler | Coroutine-capable GCC for the CPU11–CPU13 staged profiles; compatible GCC/Clang for earlier profiles | Compile Verilator-generated simulation code |

The Verilator wheel is a **third-party distribution**, not an official Veripool binary release. Its [maintainer page](https://pypi.org/project/verilator-dspsim/5.54.0/) describes its provenance. [Upstream installation instructions](https://verilator.org/guide/latest/install.html) provide the alternative source build. UVM is downloaded from [Accellera's release page](https://accellera.org/downloads/standards/uvm), not a moving GitHub branch.

## Bootstrap

```sh
make bootstrap
make test CPU=1 SEED=1
make regress-all
```

`CPU=1` is the default. `make regress-all` runs the CPU1–CPU13 campaigns serially; it can take substantially longer than one standalone test. CPU11 and CPU12 have [finite qualification targets](cpu11-cpu12-qualification.md), including CPU11 bounded formal checks and CPU12 matched frontend measurements. CPU13 also has executable regression, coverage and qualification targets; its [validation record](../cores/cpu13/validation.md) tracks the current evidence. CPUs14–28 have specifications but no executable targets; inspect one with `make plan CPU=N`. Selecting a planned CPU for a build fails explicitly.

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
| `qualification CPU=11` / `CPU=12` / `CPU=13` | Execute the complete campaign and additional stage gates, recompute finite certificates and bind requirements after all pass. |
| `graduation CPU=N` | Require closed requirements and current execution evidence; CPU11–CPU13 additionally recompute their complete qualification from raw products. |

The selected UVM test defaults to that CPU's smoke test. See [verification.md](verification.md) for acceptance rules and the validation records for [CPU1](../cores/cpu01/validation.md), [CPU2](../cores/cpu02/validation.md), [CPU3](../cores/cpu03/validation.md), and [CPU4](../cores/cpu04/validation.md).

| Output | CPU1 | CPU2–CPU13 (`cpuNN`) |
|---|---|---|
| Standalone binary | `build/fast/cpu01_tb` | `build/cpuNN/fast/cpuNN_tb` for CPU2–CPU4; `build/cpuNN/fast/cpuNN_fast` for CPU5–CPU13 |
| UVM binary | `build/uvm/cpu01_uvm` | `build/cpuNN/uvm/cpuNN_uvm` |
| Logs and `summary.json` | `build/results/` | `build/cpuNN/results/` |
| Per-run coverage | `build/coverage/` | `build/cpuNN/coverage/` |
| Merged coverage | `build/coverage-merged.dat` | `build/cpuNN/coverage-merged.dat` |
| Annotated sources | `build/coverage-annotated/` | `build/cpuNN/coverage-annotated/` |
| Standalone waveform (CPU1–CPU4) | `build/cpu01.vcd` | `build/cpuNN/cpuNN.vcd` for CPU2–CPU4 |

CPU3/CPU4 unit binaries are `build/cpuNN/unit/cpuNN_unit_tb`. The CPU4 SoC binary is `build/cpu04/soc/cpu04_soc_tb`. Published evidence lives beside each CPU under `cores/cpuNN/verification/evidence/`; CPU11–CPU13 qualification produces `canonical-campaign.json` plus per-scenario and gate certificates when the required execution products are complete. Generated working results remain under `build/`. CPU11 and CPU13 formal models, logs and witnesses use `build/cpuNN/formal/`, with their compact certificates in `cores/cpuNN/verification/formal/evidence.json`. Consult each validation record for the evidence actually available.

CPU4's canonical SoC campaign uses `cores/cpu04/firmware/protected_demo.hex`, its assembly listing, manifest, and image-construction utility. The runner rejects a `+FIRMWARE` override because an unrelated image would not match that provenance. A custom firmware experiment needs its own declared workload identity and result record; changing the plusarg alone cannot turn it into the canonical campaign.

## CPU5–CPU13 manifest-driven targets

Each advanced CPU declares ordered sources, asset dependencies, exact commands, minimum checked work and negative fatal IDs in `cores/cpuNN/verification/sources.json`. CPU5–CPU12 use `tools/advanced.py` with the same evidence hooks as CPU1–CPU4. It adds `arch-test`, `fp-test` and `l2-test` for CPU5; `unit-test CPU=5` runs all three. CPU5's `soc-regress` executes supervisor firmware at the three standard timing configurations. CPU6/CPU7 have their own protocol/predictor unit campaigns and full-core programs. CPU8–CPU10 add `inherited-test`, `smp-test` and `execution-test`; their `unit-test` targets include the scheduler/renaming configurations and iterative execution checks. CPU13 uses its own source-bound runner and reporting adapters, described below. Each stage selects its own UVM test classes and top, with shared components and source dependencies listed explicitly.

CPU11 and CPU12 also use these manifest-driven commands. Their current manifests preserve the original 137/146 canonical runs and extend them to 160/199 outcomes across 17/29 compiled tiers. Consult the [CPU11](../cores/cpu11/verification/tests.md) and [CPU12](../cores/cpu12/verification/tests.md) test maps for their memory, frontend, predictor, service, coherent and measurement campaigns. `make regress` executes the declared simulation runs; `make qualification` additionally recomputes the complete finite products and stage gates and binds requirements only after all have passed.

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

The default `JOBS=2` limits compiler concurrency; use `JOBS=1` on a memory-constrained machine. UVM generates substantially more C++ than a small standalone core. The earlier UVM profiles bound generated compilation groups and use `-O0`. CPU11–CPU13 use the staged profiles described below. Budget several GiB of free disk during a large build, plus space for retained logs, waveforms, coverage and isolated mutation experiments. Successful advanced builds remove reproducible C++/object/PCH intermediates while retaining executable and provenance.

CPU1–CPU4 standalone benches accept `+VCD` to write the waveform listed above. CPU5–CPU13 default campaigns use checked transaction logs; waveform experiments require explicit dump instrumentation and a trace-enabled build. VCD avoids an additional FST compression-library dependency in the baseline. Keep waveforms disabled for normal regressions unless debugging; logging and coverage remain enabled through their respective targets.

Changing a tool binary or its flags is not itself a source dependency tracked by every generated Makefile. Run `make clean` when changing toolchain versions or switching major coverage/trace/build options, then rebuild. This removes the entire `build/` tree, including all cores' results, so preserve evidence you need before cleaning. The CI job starts from a clean checkout.

## CPU11/CPU12 staged compilation

The recorded profile is `cpu11-12-staged-split500-o1-gc10-32768-v1` in `tools/advanced.py`. Verilator first generates code with `--cc --exe --main --output-split-cfuncs 500`, then exits before a separate Make invocation compiles and links it. This releases the elaborated Verilator model before the host compiler needs memory. Assertions and timing remain enabled; the UVM build retains coverage and tracing.

The host build uses `OPT_FAST=-O1`, `OPT_SLOW=-O0` and GCC garbage-collection parameters `--param=ggc-min-expand=10 --param=ggc-min-heapsize=32768`. These GCC options make a coroutine-capable GCC compiler the supported host compiler for this profile. The build log records the profile and exact generation/link commands. A different host profile requires a separately recorded build; source-bound stamped binaries are never adopted from unexplained outputs.

## CPU13 resumption, coverage and supplemental controls

CPU13 retains the separate `cpu13-staged-split500-groups16-o0-gc10-32768-v1` profile in `tools/cpu13.py`, with `OPT_FAST=-O0` and `OPT_SLOW=-O0`. `make regress CPU=13 JOBS=1 CPU13_WORKERS=2` selects the pinned bootstrap installation, revalidates existing run records, and executes missing or stale canonical commands through `tools/cpu13-resume.py`. `CPU13_WORKERS` controls independent run processes, not compiler jobs. Each new record binds the supervisor identity, exact simulator command, host deadline and actual exit. The default two-hour host deadline accommodates exhaustive products; simulated watchdogs and acceptance thresholds remain unchanged.

The canonical inventory is 751 outcomes across 35 tiers, including 428 UVM outcomes: 408 positives and 20 exact UVM negatives. `make coverage CPU=13` requires the exact positive UVM inventory and uses the native coverage tool to merge every counter. It preserves raw databases and their original source names. A separate `coverage-annotation.dat` maps source paths to checked local files for display, and `coverage-report.json` records those mappings and identities. Imported runner paths cannot silently discard uncovered counters or make rejected coverage eligible.

After the eight canonical smoke controls have passed, the [fusion-smoke helper](../tools/test-cpu13-fusion-smoke.py) requires both programs to exercise each enabled fusion result boundary. It also runs eight supplemental omissions, each requiring the exact `CPU13_FUSION_EMPTY` rejection. Those eight negatives are separate from the 751 canonical outcomes. Their private coverage outputs are deleted and never merged.

```sh
make qualification CPU=13 JOBS=1 CPU13_WORKERS=2
make graduation CPU=13
```

Qualification invokes the supplemental helper and the original CPU13 formal flow, then recomputes and binds the full contract. Graduation calls the helper with `--validate` and rechecks existing artifacts; it does not create missing simulation results. The [CPU13 test map](../cores/cpu13/verification/tests.md) gives the individual commands, and the [validation record](../cores/cpu13/validation.md) states the current completion status.

## CPU11 bounded formal tools

The formal bootstrap is separate from simulation bootstrap:

```sh
bash cores/cpu11/verification/formal/bootstrap.sh
python3 cores/cpu11/verification/formal/run.py --timeout 3600
python3 cores/cpu11/verification/formal/run.py --validate
```

Its [hash-pinned requirements](../cores/cpu11/verification/formal/requirements-linux-x86_64.txt) target CPython 3.12 on Linux x86-64. They include YoWASP Yosys/Slang/SMTBMC `0.71.0.0.post1285`, its pinned WebAssembly runtime, and the `yices-solver==2.6.5.post24` distribution providing native Yices 2.6.5. Z3 continues to service simulation constrained randomization; native Yices runs the formal SMTBMC queries.

The runner records tool and source hashes, exact reviewed frontend transformations, generated SMT models, safety/cover logs and concrete VCD witnesses. Each of eight bounded cases must pass safety and reach all four required covers. The 3,600-second limit applies to each tool invocation and changes no proof bound or assumption. The [formal guide](../cores/cpu11/verification/formal/README.md) defines the checked configurations and limits.

`make qualification CPU=11 JOBS=1` invokes formal bootstrap and the full proof gate after the simulation campaign. `make qualification CPU=12 JOBS=1` instead derives its inherited and frontend-measurement gates from CPU12's own executed campaign. Both conclude by requiring fresh graduation validation.

CPU13 has its own [pinned formal flow](../cores/cpu13/verification/formal/README.md), bootstrapped by `bash cores/cpu13/verification/formal/bootstrap.sh`. Its original `run.py` requires fourteen actual-RTL safety cases and 84 reachability covers, using its separately pinned Z3 configuration and solver regression. `python3 cores/cpu13/verification/formal/run.py --validate` rechecks complete stored models, commands, source identities and witnesses. CPU11's Yices configuration and results do not substitute for CPU13 evidence.

## Build and run provenance

Builds call the stage's provenance helper before compiling and after linking: CPU1–CPU12 use `tools/evidence.py`, while CPU13 uses `tools/cpu13_evidence.py`. Input snapshots are checked for changes before the executable's SHA-256 is recorded in its `.build.json` sidecar. Normal runners validate that build and bind each accepted result to the binary, source inputs, runner scripts, command, log and coverage hashes in a `.run.json` sidecar. Reports and coverage merging reject missing, stale or mixed identities.

An executable created before these hooks, or lacking its manifest, must be rebuilt with the normal targets. Do not manufacture a sidecar to make an unexplained binary acceptable. Historical development records can retain their original paths and circumstances, but they cannot substitute for a fresh current-source run. Moving source into per-CPU folders changes its build identity even when the text is unchanged. The CPU3/CPU4 validation pages therefore distinguish exploratory baseline observations from canonical results produced after the folder migration.

CPU4's SoC build also snapshots the firmware assembly, generated image, manifest, and construction utility. Unit and SoC runners validate their own non-vacuity summaries before recording a passing sidecar; they are not accepted merely because the simulator exited successfully. CI uses the same before/after build hooks. These records support reproducibility; they are not a cryptographic attestation of compiler behavior or a substitute for the checks themselves.

## Limits

The authored CPUs, bus models, architectural oracles, UVM classes, and assertions are SystemVerilog. Assembly firmware and Python construction/build/report utilities support execution and reproducibility; they do not replace a CPU with a software behavioral implementation. Verilator necessarily generates C++ for simulation, and the pinned solver services constrained randomization.

Recent Verilator releases substantially expanded UVM, constrained randomization, and covergroup support; consult the [upstream revision history](https://verilator.org/guide/latest/changes.html) and [UVM tracking issue](https://github.com/verilator/verilator/issues/1538) for feature-specific limitations. This flow verifies the subset actually exercised by this repository. It is not evidence that every UVM feature, assertion construct, four-state behavior, or other simulator workflow is supported. CPU11 and CPU13 have the separate bounded formal flows described above. CDC/RDC, physical UART/PHY, synthesis/PPA, FPGA, silicon and broader formal claims require their own tools and evidence.
