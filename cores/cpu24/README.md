# CPU24 — Heterogeneous CPU and matrix system

**The [cumulative CPU24 system](sync/README.md) builds on CPU23.** Start with the [ordered local RTL](sync/rtl.f) and the [current requirement ledger](sync/requirements.json). Run `make report CPU=24` from the repository root to check both the original campaign and the integration evidence.

## Original development build

CPU24 adds two compatible out-of-order SMT2 profiles, task handoff, retained sleep and a coherent signed INT8 matrix engine to the four-domain CPU22 machine. The 64-tile configuration has 128 harts. Both profiles expose 256-bit vector registers. The large profile has two physical vector lanes and eight decoded-operation cache entries. The compact profile has one lane and two entries.

The [original validation report](validation.md) covers the three CPU22-based development waves. Its measurements and integration status refer to that earlier build.

## Run the design

Use the stage Makefile from the repository root. The archive check needs Python 3.10 or later and no simulator.

```sh
make -C cores/cpu24 report
python3 tools/coverage-audit.py --cpu 24 --validate-evidence
make -C cores/cpu24 wave1
make -C cores/cpu24 wave2
make -C cores/cpu24 guest LINUX_TAR=/absolute/path/linux-6.12.60.tar.xz
make -C cores/cpu24 wave3
```

| Target | What it runs |
|---|---|
| `test` | Eight-hart programs, capability and power checks, two tile sizes, retained FIFO and DMA permission tests |
| `wave1` | Matrix lint, control, DMA, queue and matrix simulations |
| `wave2` | Wave 1 plus both inherited SMT profiles, translation, static hierarchy checks, bounded proofs, UVM and targeted mutations |
| `wave3` | Firmware image comparison, mixed and homogeneous pools, coherent DMA recovery, 128-hart scale and relocation, dual kernel entry |
| `regress` | All three waves |
| `replay` | Execute the archived campaigns and compare ordered observations with the checked-in record |
| `report` | Validate local inputs, source hashes, measured counts, omissions and scenario bindings |

Use GNU make, GNU C++, Verilator 5.054 with timing and assertions, Accellera UVM 2020.3.2, pyslang 12.2.0 and pyosys 0.71.post40. Set `VERILATOR` to the executable and `UVM_HOME` to the directory containing `src/uvm_pkg.sv` if needed. The repository bootstrap supplies Verilator and UVM. When using its local Python installation, put `.tools/python` on `PYTHONPATH` and `.tools/python/verilator/bin` on `PATH`. Use `JOBS=1` for a low-memory build. Build products live under `obj_dir`.

The image check uses GNU RISC-V binutils with prefix `riscv64-linux-gnu-`. The kernel build also needs a RISC-V Linux compiler, standard Linux build prerequisites and dtc. Use an empty guest build directory for the first build. To reuse an existing pinned image, pass `GUEST_DIR=/absolute/path/to/build` to `kernel`, `wave3`, `regress` or `replay` and skip `guest`. The [image manifest](kernel/pinned.json) pins the binary, configuration, device tree, memory image and symbols.

## Read the design

CPU24 combines the existing large cores with compact out-of-order cores and a matrix accelerator. The [single-ISA heterogeneous multicore study by Kumar et al.](https://research.google/pubs/single-isa-heterogeneous-multi-core-architectures-the-potential-for-processor-power-reduction/) motivates matching work to execution resources. The [TPU study](https://arxiv.org/abs/1704.04760) illustrates the separate value of local storage and specialized matrix dataflow. Neither paper supplies a promised performance or power figure for this RISC-V design.

Start at [cpu24_system](rtl/cpu24_system.sv) and its [ordered sources](rtl.f). Follow the [contract](contract.md) through the profile selector, migration mailbox, coherent ingress and matrix queue. The [test map](verification/tests.md) links each [scenario](verification.md) to its executable witness.

### Trace a handoff and a tile

1. Run `obj_dir/litmus/sim +MIGRATE +POWER +TRACE` after building `litmus`. Harts 0 and 4 leave the packed input words `0x04030201` and `0x08070605` in shared memory. The trusted runtime submits a 2 × 2 product when both writes have reached the directory.
2. Each task releases its saved frame, acquires its partner's frame and jumps to the saved continuation. With `vstart=1`, the resumed vector add preserves element zero and increments elements one through three. The assembly branches to an error trap on any mismatch.
3. The first outer product multiplies the column (1, 3) by the row (5, 6). Its four accumulators hold 5, 6, 15 and 18. The second multiplies (2, 4) by (7, 8), giving final values **19, 22, 43 and 50**.
4. Sleep is requested with DMA active. The machine drains, isolates and acknowledges sleep. In the recorded run the wake marker appears at cycle 733. The scheduler port transfers a separate retained frame while both endpoint tiles are off. After resume, hart 0 polls the last output, fences, checks all four values and reaches WFI. The bench checks one interrupt-bearing completion with four visible words.
5. For a negative experiment, run `make -C cores/cpu24 mutations`. Reverting the same-cycle abort fix lets a command escape cancellation on dequeue. The checker demands the expected terminal failure, then discards the temporary mutant.

### When does the larger tile help?

A 2 × 2 tile can reuse each input twice. For the 16 × 16 × 16 experiment, the logical DMA payload fell from 9,216 to 5,120 bytes. With a single output, the second lane has no useful work. The measured seed-24 latency rose from 31 to 41 cycles. Use [the raw observations](verification/observations.txt) to compare the same shape and pattern across both seeds before choosing a tile size.
