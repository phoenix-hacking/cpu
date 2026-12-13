# CPU20 wave plan

| Wave | Scope | Executable gate |
|---|---|---|
| 1 | V001–V003. Build the four-way bank, predictor training and live capacity controls. | [Policy and address sweeps](tb/cpu20_policy_tb.sv), [independent byte and metadata model](tb/cpu20_monitor.sv), three deterministic seeds, live dirty resize and [UVM](verification/uvm/cpu20_uvm_top.sv). |
| 2 | V004–V007 and parts of V011–V012. Connect autonomous prefetch sources, a bounded external helper port and all 16 mesh homes. | Repeat Wave 1, add revocation, phase changes, saturation, 15 workload and policy combinations, paired 32-hart programs, and five fault builds. |
| 3 | Finish V005, V008–V012 and G001. | Integrate the shared L2 TLB, page-walk cache and multiple walkers. Check permission and invalidation generations for all merged requesters. Qualify live restart, helper integration, inherited suites and huge-page workloads. |

The [requirements ledger](verification/requirements.json) tracks each original obligation separately. Passing a wave covers its finite profile. Broader stage graduation is open. See the [hardware contract](contract.md) and [measurements](validation.md).
