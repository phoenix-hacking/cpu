# Verification assets

[CPU1–14 standalone results and open requirements](standalone/README.md)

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
| CPU5: RV64, floating point and Sv39 | [Contract](../cores/cpu05/verification/contract.md), [test map](../cores/cpu05/verification/tests.md) | [Validation](../cores/cpu05/validation.md) |
| CPU6: coherent two-hart system | [Contract](../cores/cpu06/verification/contract.md), [test map](../cores/cpu06/verification/tests.md) | [Validation](../cores/cpu06/validation.md) |
| CPU7: paired execution and prediction | [Contract](../cores/cpu07/verification/contract.md), [test map](../cores/cpu07/verification/tests.md) | [Validation](../cores/cpu07/validation.md) |
| CPU8: scoreboard scheduling | [Contract](../cores/cpu08/verification/contract.md), [test map](../cores/cpu08/verification/tests.md) | [Validation](../cores/cpu08/validation.md) |
| CPU9: tagged execution and data in the ROB | [Contract](../cores/cpu09/verification/contract.md), [test map](../cores/cpu09/verification/tests.md) | [Validation](../cores/cpu09/validation.md) |
| CPU10: physical register lifetime | [Contract](../cores/cpu10/verification/contract.md), [test map](../cores/cpu10/verification/tests.md) | [Validation](../cores/cpu10/validation.md) |
| CPU11: memory speculation and replay | [Contract](../cores/cpu11/verification/contract.md), [test map](../cores/cpu11/verification/tests.md) | [Validation](../cores/cpu11/validation.md), [canonical campaign](../cores/cpu11/verification/evidence/canonical-campaign.json) |
| CPU12: decoupled four-wide frontend | [Contract](../cores/cpu12/verification/contract.md), [test map](../cores/cpu12/verification/tests.md) | [Validation](../cores/cpu12/validation.md), [canonical campaign](../cores/cpu12/verification/evidence/canonical-campaign.json) |
| CPU13: fusion and decoded-operation cache | [Contract](../cores/cpu13/verification/contract.md), [test map](../cores/cpu13/verification/tests.md) | [Validation](../cores/cpu13/validation.md), [feature measurements](../cores/cpu13/verification/evidence/decode-experiments.json) |

Each CPU's `verification.md` is the authoritative stage-specific scenario specification. Stable `CPUxx-Vxxx` identifiers make failures, coverage holes, and review evidence traceable to requirements. Authored environments live in each CPU's `verification/uvm/`; local contracts, test mappings, and maintained evidence snapshots stay in that CPU's `verification/` directory. This root directory holds the curriculum-wide suite index and navigation.

CPU1 through CPU13 have executable SystemVerilog testbenches and UVM environments in their own CPU folders. CPU11 and CPU12 have completed their declared finite curriculum qualification; CPU13's current qualification status is maintained in its linked validation record. CPUs14–28 have suite specifications and no executable DUT-specific suites. A skipped, missing, or unimplemented suite is not a pass.

CPU3 adds a compressed/arithmetic/cache unit suite. CPU4 adds CSR/PMP/peripheral/fabric units and a complete protected-firmware SoC campaign. `make regress CPU=N` runs the required layers for one implemented CPU; `make regress-all` runs CPU1–CPU13 serially. `make report CPU=N` validates existing source-bound runs and creates the working `summary.json`. CPU1 retains its historical `build/results/` path; CPU2–CPU13 use `build/cpuNN/results/`.

CPU13's manifest has 751 canonical outcomes. Its eight supplementary fusion-smoke omission negatives are a separate check that each smoke program exercises the mechanism; their coverage is discarded and they do not change the canonical outcome count. The final graduation gate revalidates both the canonical campaign and these controls.

The validation pages distinguish current canonical reports from explicitly labeled baseline observations. They also retain unclosed work: CPU2's historical UVM result is 69/70 defined bins with AUIPC open, CPU3's UVM compressed subset is smaller than its standalone/unit coverage, and CPU4's protected firmware is not an RTOS qualification. Full graduation, formal, physical, and certification claims require their own evidence.
