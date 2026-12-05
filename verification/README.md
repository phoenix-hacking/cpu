# Verification assets

- [Methodology and closure rules](../docs/verification.md)
- [UVM component guide](../docs/uvm.md)
- [CPU1 interface contract](cpu01-contract.md)
- [Per-stage suite index](suite-index.json)
- [Measured validation](../docs/validation.md)

Each CPU's `verification.md` is the authoritative stage-specific scenario specification. Stable `CPUxx-Vxxx` identifiers make failures, coverage holes, and review evidence traceable to requirements.

CPU1 has executable SystemVerilog testbenches. CPUs2–28 currently have suite specifications and no executable DUT-specific suites. Their status must remain explicit until implementation and recorded execution exist. A skipped, missing, or unimplemented suite is not a pass.
