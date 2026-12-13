# Building and checking CPU25

Run from the repository root. The stage is self-contained for simulation. The repository provides the cumulative archive checker, hardware audit and tool installation. Use an ordinary build directory with ample space for the Verilator models. One or two build workers are sufficient. Avoid running multiple large processor builds at the same time on a small machine.

## Audit the saved run

```sh
make report CPU=25
make graduation CPU=25
make flat-check
```

The first command checks the local source hashes and reconstructs the observed counts, including the 23 omission tests. The second checks the mandatory interactions and follows the CPU22 parent evidence. The third checks local file ownership and runs the repository portability tests. The parallel branch retains CPU24 as the eventual curriculum prerequisite.

## Run the RTL

Use Verilator 5.054, Accellera UVM 2020.3.2 with `UVM_NO_DPI`, Python with `pyosys==0.71.post40` including `read_slang`, a C++ compiler, make, and GNU RISC-V cross-binutils. The [kernel pin file](kernel/pinned.json) records GCC 14.2, binutils 2.44 and dtc 1.7.2. The [common UVM notes](../../docs/uvm.md) cover the dependency setup. If the distribution lives elsewhere, pass `UVM_HOME` pointing to the folder containing `src/uvm_pkg.sv`.

| Target | Work |
|---|---|
| `make wave1 CPU=25` | Lint, framing, reset and sideband, clock ratios, dirty-owner transport and device tests, 8-tile direct, hashed and broadcast cases |
| `make wave2 CPU=25` | Wave 1, replay pressure and tier ablation, both 64-tile fabric settings, inherited processor and VM tests, UVM, SAT and four compiled mutants |
| `make wave3 CPU=25 GUEST_DIR=/absolute/path/to/build` | 128-hart fixed and moving-page programs, eight-hart ordering, both kernel leaders and independent ROM assembly |
| `make hardware-check CPU=25` | Preprocess the hardware build, check static loop bounds and elaborate the 64-tile hierarchy |
| `make qualification CPU=25 GUEST_DIR=/absolute/path/to/build` | Check the archive, re-execute all measured jobs, compare normalized observations and run graduation |

To build the guest in a fresh tree, replace `GUEST_DIR` with `LINUX_TAR=/absolute/path/to/linux-6.12.60.tar.xz`. The [builder](kernel/build.sh) verifies the source archive and applies the CPU22 boot probes locally. The [runner](kernel/run.py) verifies the image, configuration, device tree, ROM and symbols before and after execution. No user-space files are required. To reuse a guest built by this stage, point `GUEST_DIR` at `cores/cpu25/obj_dir/guest/build`. Simulation products stay under `obj_dir`.

Targeted runs also work inside the CPU25 folder. For example, `make package` runs the atomic and failure cases, `make recovery` polls the register interface through resets, `make cdc` varies both clocks and `make formal` runs the reduced proofs and structural checks. `make test SEED=25` selects the reference eight-tile fabric run. The CPU baseline uses seeds 1 and 42, translation uses 22, 71 and 2026, and the remaining schedules are deterministic.

## Integrating the later stages

Keep the CPU22 results and local inheritance hashes as a comparison record. For the cumulative version, connect CPU23's translated device identity, permissions, invalidation and guest interrupt routing at the bridge. Add CPU24's accelerator references to the drain and shootdown debt. Recheck the end-to-end context, new packet widths, credit reservations and poison propagation. Run the guest and accelerator regressions through the links, repeat CPU25 qualification and then update the active predecessor and evidence. A clean source merge alone cannot establish these results.
