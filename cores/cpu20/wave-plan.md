# CPU20 wave plan

| Wave | Scope | Executable gate |
|---|---|---|
| 1 | V001–V003. Build the four-way bank, predictor training and live capacity controls. | [Policy and address sweeps](tb/cpu20_policy_tb.sv), [independent byte and metadata model](tb/cpu20_monitor.sv), three deterministic seeds, live dirty resize and [UVM](verification/uvm/cpu20_uvm_top.sv). |
| 2 | V004–V007 and parts of V011–V012. Connect autonomous prefetch sources, a bounded external helper port and all 16 mesh homes. | Repeat Wave 1, add revocation, phase changes, saturation, 15 workload and policy combinations, paired 32-hart programs, and five fault builds. |
| 3 | Exercise V005 and V008–V012. Advance G001. | [Shared translation tests](verification/wave3/cpu20_vm_tb.sv), [live supervisor remapping](verification/wave3/cpu20_remap.sv), [bounded pointer and reset tests](verification/wave3/cpu20_pointer_tb.sv), [32-hart restart](tb/cpu20_system_tb.sv), [paired workloads](verification/wave3/cpu20_inherited_tb.sv), two-hart Linux and negative checks. |

The [requirements ledger](verification/requirements.json) tracks each original obligation separately. Passing a wave covers its finite profile. The [G001 replay](graduation/README.md) completes the finite contract with the CPU19 comparison, full-address bank UVM, recovery tests, mixed Sv39 programs and two 32-hart Linux entries. See the [hardware contract](contract.md) and [measurements](validation.md).
