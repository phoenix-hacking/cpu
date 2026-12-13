# Reproducing CPU22

Run commands at the repository root. The local [Makefile](Makefile) also builds from a detached CPU22 directory with VERILATOR and UVM_HOME set. A detached report verifies the local archive. The repository report additionally requires the CPU21 archive, the matching source versions and the earlier graduation checks.

| Goal | Command | What runs |
|---|---|---|
| Read existing evidence | `make report CPU=22` | Hashes, measured coverage, prerequisites and negative archive controls |
| Wave 1 | `make wave1 CPU=22` | Eight tiles with direct, hashed and broadcast mappings |
| Wave 2 | `make wave2 CPU=22` | Wave 1 plus both 64-tile fabrics, UVM, inheritance, SAT and mutations |
| Wave 3 | `make wave3 CPU=22 GUEST_DIR=/path/to/build` | Both 128-hart runs, eight-hart ordering program, image checks and two Linux boots |
| Full live qualification | `make qualification CPU=22 LINUX_TAR=/path/to/linux-6.12.60.tar.xz` | Integrated hardware checks, all three waves and archive audit |
| Compare fresh results | `make replay CPU=22 GUEST_DIR=/path/to/build` | Rerun the measured jobs and compare counters, coverage and negative outcomes |
| Individual tests | `make litmus CPU=22`, `make migrate CPU=22`, `make uvm CPU=22` | Run an individual test without Linux |
| Standalone source check | `make curriculum-check` | Validate file lists, local paths, manifests and documentation |

Use the [repository toolchain](../../docs/verification.md) with Verilator 5.054 and Accellera UVM 2020.3.2. The formal runner imports Pyosys 0.71.post40. The UVM make step groups generated translation units for compilation. It leaves the SystemVerilog and UVM sources unchanged. Use JOBS=2 on a modest host. Hierarchical builds use precompiled headers and need several GiB of free space.

The kernel build requires a RISC-V Linux cross toolchain, dtc, the normal Linux build dependencies and the original Linux 6.12.60 tar.xz. The archive SHA-256 is checked before extraction. For a separate build, run the following commands in the CPU22 directory.

```sh
bash kernel/build.sh /path/to/linux-6.12.60.tar.xz /path/to/empty-work-directory
make kernel GUEST_DIR=/path/to/empty-work-directory/build
```

[Guest pins](kernel/pinned.json) identify the compiler, linker, device tree, Image, kernel configuration, linked symbols and memory image used here. The boot runner rejects changed hashes. Use an empty output directory for a new guest. [The installer](kernel/install.py) modifies only that disposable source tree. Generated guest binaries and extracted Linux sources stay out of Git.

The five fabric runs use SEED=22. The inherited program cases use seeds 1 and 42. VM seeds are 22, 71 and 2026. UVM, the assembly tests and the two boot orders use deterministic schedules. For a new fabric seed use `make test CPU=22 SEED=71`. Running a new seed leaves the archive untouched.
