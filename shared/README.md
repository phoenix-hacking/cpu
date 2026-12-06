# Shared implementation components

The RV32I decoder and ALU in `rtl/` are reused by the implemented stages. A CPU's own RTL, testbench, UVM, contract, firmware and evidence live under its `cores/cpuNN/` folder.

Reuse is explicit in the root Makefile's source lists:

| Stage | Earlier components used |
|---|---|
| CPU2 | CPU1 retirement types, architectural reference and stimulus encoders |
| CPU3 | CPU1 retirement types and CPU2 pipeline observation types; CPU3 owns a separate independent RV32IMC reference |
| CPU4 | CPU3's five-stage pipeline, aligner, M/C units and I/D caches; CPU4 owns the privilege controller, SoC, firmware and privileged reference extension |

The CPU4 engine is intentionally the same verified CPU3 engine. It receives permission and control inputs from CPU4's controller. This makes the technology change visible without copying a second version of the same pipeline. Generic build and evidence tools remain under `tools/`; generated simulation files remain under the ignored `build/` tree.
