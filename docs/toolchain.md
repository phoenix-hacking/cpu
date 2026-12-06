# Reproducible simulation toolchain

## Pinned baseline

| Component | Version/source | Purpose |
|---|---|---|
| Verilator | 5.054, upstream tag `v5.054`, commit `bbb60a403932a9f695cb6ff001ceb73de6ad9234` | Compile SystemVerilog, assertions, coverage, timing, UVM |
| Linux wheel | `verilator-dspsim==5.54.0` | Prebuilt Linux x86_64 distribution used by bootstrap |
| UVM | Accellera IEEE1800.2 reference implementation 2020.3.2 | Class library |
| Z3 | `z3-solver==4.15.4.0`, executable reports4.15.4 | Constraint solving |
| Python | 3.12+ with pip | Install pinned tool packages; no CPU behavioral model |
| C++ compiler | Coroutine-capable GCC/Clang | Compile Verilator-generated simulation code |

The Verilator wheel is a **third-party distribution**, not an official Veripool binary release. Its [maintainer page](https://pypi.org/project/verilator-dspsim/5.54.0/) describes its provenance. [Upstream installation instructions](https://verilator.org/guide/latest/install.html) provide the alternative source build. UVM is downloaded from [Accellera's release page](https://accellera.org/downloads/standards/uvm), not a moving GitHub branch.

## Bootstrap

```sh
make bootstrap
make regress CPU=1
make regress CPU=2
```

`CPU=1` is the default. `make regress-all` runs CPU1 followed by CPU2 serially. CPUs3–28 have specifications but no executable targets; inspect one with `make plan CPU=N`.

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
make regress CPU=2
make coverage CPU=2
make report CPU=2
```

`test` runs strict RTL lint and the standalone suite. `regress` runs the selected core's standalone and UVM campaigns plus curriculum checks; CPU2 also runs isolated RTL mutations. `coverage` merges successful UVM databases, excluding intentional checker failures. `report` validates complete prerequisite results and emits `summary.json`; it is not a command to run missing tests. See [verification.md](verification.md) for acceptance rules and [the validation records](validation.md) for CPU1 or [CPU2](cpu02-validation.md) for measured results.

| Output | CPU1 | CPU2 |
|---|---|---|
| Standalone binary | `build/fast/cpu01_tb` | `build/cpu02/fast/cpu02_tb` |
| UVM binary | `build/uvm/cpu01_uvm` | `build/cpu02/uvm/cpu02_uvm` |
| Logs and `summary.json` | `build/results/` | `build/cpu02/results/` |
| Per-run coverage | `build/coverage/` | `build/cpu02/coverage/` |
| Merged coverage | `build/coverage-merged.dat` | `build/cpu02/coverage-merged.dat` |
| Annotated sources | `build/coverage-annotated/` | `build/cpu02/coverage-annotated/` |
| Standalone waveform | `build/cpu01.vcd` | `build/cpu02/cpu02.vcd` |

## Build resources and traces

The default `JOBS=2` keeps compiler concurrency modest. UVM generates substantially more C++ than the small CPU alone. The Makefile bounds generated compilation groups and compiles them at `-O0` to reduce memory demand. A larger machine can increase `JOBS`; a smaller machine can use `JOBS=1`. Budget several GiB of free disk per UVM build for generated sources, objects and logs, with additional space for waveforms and isolated mutation builds.

Pass `+VCD` to the selected standalone binary to write the waveform listed above. VCD avoids an additional FST compression-library dependency in the baseline. Keep waveforms disabled for normal regressions unless debugging; logging and coverage remain enabled through their respective targets.

Changing a tool binary or its flags is not itself a source dependency tracked by every generated Makefile. Run `make clean` when changing toolchain versions or switching major coverage/trace/build options, then rebuild. This removes the entire `build/` tree, including both cores' results, so preserve evidence you need before cleaning. The CI job starts from a clean checkout.

## Build and run provenance

The Makefile calls `tools/evidence.py begin-build` before compiling and `finish-build` afterward. Input snapshots are checked for changes before the executable's SHA-256 is recorded in its `.build.json` sidecar. Normal runners validate that build and bind each accepted result to the binary, source inputs, runner scripts, command, log and coverage hashes in a `.run.json` sidecar. Reports and coverage merging reject missing, stale or mixed identities.

An executable created before these hooks, or lacking its manifest, must be rebuilt with `make clean` and the normal targets. Do not manufacture a sidecar to make an unexplained binary acceptable. Development evidence may explicitly disclose a `registration_note` for a previously validated local binary; that is a recorded migration circumstance, not the fresh-build workflow. CI uses the normal before/after build hooks. These records support reproducibility; they are not a cryptographic attestation of compiler behavior or a substitute for the checks themselves.

## Limits

Recent Verilator releases substantially expanded UVM, constrained randomization, and covergroup support; consult the [upstream revision history](https://verilator.org/guide/latest/changes.html) and [UVM tracking issue](https://github.com/verilator/verilator/issues/1538) for feature-specific limitations. This flow verifies the subset actually exercised by this repository. It is not evidence that every UVM feature, assertion construct, four-state behavior, or other simulator workflow is supported.
