# Reproducing CPU26

Start at the repository root. The audit needs Python 3 and the committed tree only.

```sh
make report CPU=26
python3 tools/coverage-audit.py --cpu 26 --validate-evidence
```

The expected ledger is 12 checked and one open. The cumulative `--require-closed` gate must still reject graduation on this branch.

## Rebuild the measurements

Use Verilator 5.054 with assertions, Accellera UVM 2020.3.2, GNU Make, GCC, Python 3, pyosys 0.71.post40 and the RV64 Linux GNU toolchain. See the [common toolchain](../../docs/toolchain.md) and [kernel pins](kernel/pinned.json). The reference cross compiler is GCC 14.2.0. Use `VERILATOR`, `UVM_HOME`, `JOBS` and `CROSS_COMPILE` to select installed tools. The UVM translation unit uses the no-DPI configuration, grouped C++ sources and a shared precompiled header. The generated objects occupy considerable disk space. Lower JOBS on small builders.

| Target | What it runs |
|---|---|
| `make test CPU=26` | ECC, scrub, parity, directory, reporting, reset, service and isolation tests |
| `make wave1 CPU=26` | Lint, tests, ECC proof, host EDAC replay, mutation controls and logic cost |
| `make wave2 CPU=26` | Pipeline deposits, paired SMT execution, inherited workloads and translation, NUMA, image check, ordering, Accellera UVM and RV64 firmware |
| `make wave3 CPU=26 LINUX_TAR=/path/to/linux-6.12.60.tar.xz` | Full 128-hart execution, migration and stop checks followed by two eight-hart Linux entries |
| `make hardware-check CPU=26` | Lint and synthesis-mode hierarchical platform elaboration |

The kernel builder verifies the tarball before extracting it into an empty work directory. An existing matching build can be used with `GUEST_DIR=/path/to/build` instead. The harness validates image digests and symbol addresses. It runs through the early kernel probes and halts there.

For a complete new run and an intentional archive refresh, keep the log outside the source tree. The record command reads the Verilator covergroup database from the same run. Only run it after a successful regression.

```sh
make regress CPU=26 GUEST_DIR=/path/to/build > /tmp/cpu26-regression.log 2>&1 &&
python3 cores/cpu26/verification/report.py --record /tmp/cpu26-regression.log &&
make report CPU=26
```

The committed [transcript](verification/transcript.txt) combines the individual successful campaigns in wave order. It contains the simulation markers, hit maps and normalized UVM bins. The auditor reconstructs the results from those records and checks hashes for local RTL, file lists, testbenches, firmware, kernel inputs, build recipes, requirement mappings and verification scripts. The archive does not hold full compiler logs or generated binaries.

## Later integration

1. Carry the local protections forward onto the cumulative CPU25 implementation after CPU23 and CPU24 have been incorporated. Keep CPU26 independently buildable.
2. Connect authenticated device assignments, guest epochs and interrupts to the integrated translation and IOMMU paths. Repeat isolation and reuse tests against real context changes.
3. Extend the memory ledger to accelerator storage and check actual coherent-link retries against poison, reset and DMA completion. Re-run the paired observations with these shared resources.
4. Re-run all inherited suites, the CPU26 cases and the relevant kernel probes with faults disabled and with defined recoverable faults. Update measurements before reviewing G001.
