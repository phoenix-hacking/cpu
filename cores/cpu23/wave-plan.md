# CPU23 build and replay

The stage starts at CPU22 commit `6f9f5e03cb1907c19af8ea090d0b160dfca55e7e`. Keep the CPU23 folder independent when synchronizing later stages. In particular, retain the CSR type changes, DTLB and service changes, the local set of processor sources and the I/O arbitration at tile zero. A downstream copy should regenerate its own source record.

## Commands

Run these at repository root after the common tool bootstrap. Use the pinned Verilator 5.054, UVM 2020.3.2, GCC with C++20, Python 3 and Pyosys 0.71.post40. Set `VERILATOR` and `UVM_HOME` if the tools live outside the repository. The UVM build compiles small C++ batches serially to bound memory. `JOBS=1` is useful for a small machine.

| Command | What it exercises |
|---|---|
| `make report CPU=23` | Validate the recorded SV and tool outputs and source hashes without rebuilding |
| `make test CPU=23` | Fast MMU, trap routing, DMA, AIA and combined pressure tests |
| `make wave1 CPU=23` | Strict synthesis-view lint and the nested walker and trap matrices |
| `make wave2 CPU=23` | Wave 1, I/O races, interrupts, pressure, native UVM, checker mutations and SAT |
| `make hardware-check CPU=23` | Check static loop bounds and elaborate the 64-tile synthesis view hierarchically |
| `make wave3 CPU=23 GUEST_DIR=/absolute/path/to/build` | Workload images, inherited tests, litmus, device, reset, 128 harts, relocation and Linux |
| `make replay CPU=23 GUEST_DIR=/absolute/path/to/build` | Collect fresh logs and compare the complete campaign to the record |
| `make graduation CPU=23` | Enforce the stage ledger and revalidate archived prerequisites |

A detached folder supports local simulation commands without the CPU number. The cross-stage archive and full replay also need the repository. The Makefile compiles a local SMT2 hierarchical block once, then links its generated wrapper and archive into the litmus, device and platform simulations. `rtl.f` is the complete design list. `boot.f` supplies the compute build that creates the reusable block. `fast.f` is the pressure test and `uvm.f` is the separate native UVM environment.

## Reproduce the kernel images

Pass `LINUX_TAR=/absolute/path/to/linux-6.12.60.tar.xz` in place of `GUEST_DIR` to rebuild. Use the tool versions in [pinned.json](kernel/pinned.json), RISC-V GNU assembler, kernel build prerequisites, and an empty guest build directory. [build.sh](kernel/build.sh) checks the source archive. [run.py](kernel/run.py) verifies the image, DTB, config, symbols and packed RAM contents before and after each launch. The small host, guest, boot and device programs are rebuilt and compared by `make images CPU=23`. No prebuilt Linux kernel is included.

Run a single integrated workload from this folder after building `obj_dir/v4/sim`.

```sh
python3 kernel/run.py /absolute/path/to/build 0
python3 kernel/run.py /absolute/path/to/build 7
python3 kernel/run.py /absolute/path/to/build 0 --vs
python3 kernel/run.py /absolute/path/to/build 0 --vs --driver
python3 kernel/run.py /absolute/path/to/build 0 --paired
```

Use the last run to inspect the host kernel, SRET to VS, denied reference, SBI service, device doorbell, coherent response and SMP drain. `--trace` adds the leader's pre-Linux retirements. Host and guest use separate copies of the pinned image. The driver and monitor overlays occupy reserved space beyond the linked BSS, with an entry jump at the pinned probe. Matching symbol locations and original instructions are checked before patching the simulation image.

## Failure replay

Run `make rtl-mutation CPU=23` for four disposable source edits. Run `make ral-negative CPU=23` for a fifth case that instructs the UVM predictor to forget a W1C operation. The scripts require the intended checker diagnostic. A compiler failure or unrelated crash fails the check. Run `make uvm CPU=23` for the unmodified control.

To reproduce the early-host vector failure, use a disposable copy. Change the SSTATUS input in `kernel/host.S` from 0x700 to 0x100. Regenerate the overlays with `sh kernel/assemble.sh --write` and run the paired test. The guest traps on 0xc10276d7 at 0xffffffff800e0748. Restore the two host VS bits, regenerate the overlays and repeat. A VS guest cannot authorize its own vector use if HS has disabled the unit.
