# Verification assets

- [Methodology and closure rules](../docs/verification.md)
- [UVM component guide](../docs/uvm.md)
- [Reproduction and toolchain](../docs/toolchain.md)
- [Per-stage suite index](suite-index.json)

| CPU | Contract and implemented scenarios | Validation and evidence |
| --- | --- | --- |
| CPU1: multicycle RV32I | [Contract](../cores/cpu01/verification/contract.md), [stage plan](../cores/cpu01/verification.md) | [Validation](../cores/cpu01/validation.md), [summary](../cores/cpu01/verification/evidence/summary.json) |
| CPU2: five-stage RV32I | [Contract](../cores/cpu02/verification/contract.md), [test map](../cores/cpu02/verification/tests.md) | [Validation](../cores/cpu02/validation.md), [summary](../cores/cpu02/verification/evidence/summary.json) |
| CPU3: cached RV32IMC | [Contract](../cores/cpu03/verification/contract.md), [test map](../cores/cpu03/verification/tests.md) | [Validation](../cores/cpu03/validation.md), [summary](../cores/cpu03/verification/evidence/summary.json) |
| CPU4: protected MCU SoC | [Contract](../cores/cpu04/verification/contract.md), [test map](../cores/cpu04/verification/tests.md) | [Validation](../cores/cpu04/validation.md), [summary](../cores/cpu04/verification/evidence/summary.json) |

Each CPU's `verification.md` is the authoritative stage-specific scenario specification. Stable `CPUxx-Vxxx` identifiers make failures, coverage holes, and review evidence traceable to requirements. Authored environments live in each CPU's `verification/uvm/`; local contracts, test mappings, and maintained evidence snapshots stay in that CPU's `verification/` directory. This root directory holds the curriculum-wide suite index and navigation.

CPU1 through CPU7 have executable SystemVerilog testbenches and UVM environments in their own CPU folders. CPUs8–28 currently have suite specifications and no executable DUT-specific suites. Their status must remain explicit until implementation and recorded execution exist. A skipped, missing, or unimplemented suite is not a pass.

CPU3 adds a compressed/arithmetic/cache unit suite. CPU4 adds CSR/PMP/peripheral/fabric units and a complete protected-firmware SoC campaign. `make regress CPU=N` runs the required layers for one implemented CPU; `make regress-all` runs CPU1–CPU7 serially. `make report CPU=N` validates existing source-bound runs and creates the working `summary.json`. CPU1 retains its historical `build/results/` path; CPU2–CPU7 use `build/cpuNN/results/`.

The validation pages distinguish current canonical reports from explicitly labeled baseline observations. They also retain unclosed work: CPU2's historical UVM result is 69/70 defined bins with AUIPC open, CPU3's UVM compressed subset is smaller than its standalone/unit coverage, and CPU4's protected firmware is not an RTOS qualification. Full graduation, formal, physical, and certification claims require their own evidence.
