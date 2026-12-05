# Contributing to the curriculum

Keep all authored CPU RTL and behavioral verification models in SystemVerilog. Shell/Make and small metadata tools may orchestrate builds; they must not become an undisclosed replacement CPU model.

Start a stage with its lesson, explicit ISA/platform contract, and `CPUxx-Vxxx` scenario requirements. Add executable RTL and checkers before changing its manifest status. Preserve previous stages so a learner can compare working architectures.

Prefer small modules with explicit state ownership, typed interfaces, named invariants, and comments explaining architectural choices. Do not share the DUT decoder or ALU implementation with the independent reference model. A new mechanism needs a directed counterexample, random timing interactions, reset/fault coverage, and a controlled performance experiment where relevant.

Run `make regress` and `make coverage` for implemented CPU1 changes. Explain coverage gaps and preserve failing seeds. For documentation changes, run `make curriculum-check` and check links. A new CPU must add its own real build/test target; never alias an unimplemented stage to CPU1 and label that a pass.

Document limitations precisely. Tests passing is different from ISA certification, formal proof, coverage closure, timing closure, or an OS successfully booting. Use primary-source links for technical claims and keep research hypotheses separate from measured results.

Describe a change by its problem, mechanism, resulting behavior, validation, and remaining limitations. Keep generated simulators, waveforms, downloaded toolchains, full third-party PDFs, and transient build results out of git.
