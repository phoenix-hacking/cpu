# CPU23 verification plan

**Status: planned requirements and scenarios. No CPU23 DUT, executable stage suite, coverage result, or proof is claimed by this document.** Inherit every applicable CPU01–CPU22 suite; a changed implementation must re-establish the same contract. Unsupported configuration features are excluded explicitly in the manifest, never silently counted as passes.

## Environment and observation

Instantiate host/guest instruction agents, CPU translation/page-table agents, DMA device/process agents, interrupt/MSI agents, and official MMIO/queue agents. Coordinate them with virtual sequences; retain the full earlier coherence and memory-model suites.

Use a separate two-stage translation/fault model and UVM RAL predictor generated from the pinned architectural requirements. Passive monitors track CPU and IOMMU invalidation completion separately, with VMID/ASID/device/process/GSCID identities as applicable.

Use [UVM](../../docs/uvm.md) virtual sequences to coordinate independent agents. Passive monitors publish accepted requests, responses, cancellations, architectural events, and errors through analysis ports. Scoreboards identify operations by the full domain/hart/epoch/transaction tuple applicable to this stage, not response arrival order. Reset changes the epoch and resolves outstanding work under the specified reset contract. Protocol monitors check stability under backpressure and exactly one terminal outcome per accepted transaction.

## Stage scenarios

| ID | Requirement and stimulus | Independent checker / assertion or formal obligation | Functional coverage and closure evidence |
|---|---|---|---|
| CPU23-V001 | Cross VS-stage and G-stage read/write/execute permissions, page sizes, and Bare modes. | Independent nested translator applies both stages and all required page-table access permissions; no forbidden access reaches memory. | Stage mode × permission × privilege × page size × leaf/nonleaf outcome. |
| CPU23-V002 | Fault the guest access and each guest page-table access at each translation level. | Architectural trap model checks exact cause, destination, address metadata and guest state from the pinned H specification. | VS/G-stage fault × access kind × walk level × guest/host target. |
| CPU23-V003 | Reuse VMIDs, ASIDs and context slots while old translations remain cached. | Identity/generation oracle prevents cross-guest hits and verifies required invalidation before reuse. | Identifier wrap/reuse × global entry × nested cache level × same virtual address. |
| CPU23-V004 | Complete old page walks immediately before, during and after HFENCE/SFENCE completion. | Fence contract and outstanding-walk model prohibit stale repopulation within specified scope. | Fence scope × walk level × completion ordering × concurrent mapping change. |
| CPU23-V005 | Fill IOMMU invalidation queues and interleave commands, completion records and DMA. | Command ledger verifies architectural ordering and completion guarantees independently of CPU fence events. | Queue wrap/full × command type × completion delay × outstanding translation. |
| CPU23-V006 | Revoke a DMA buffer and reuse its physical page for another guest. | Versioned ownership scoreboard requires old accesses resolved before reuse and no late write into the new owner. | Read/write DMA × accepted/not accepted × cache/walk hit × revocation phase. |
| CPU23-V007 | Use identical addresses under different device/process contexts and inject malformed context entries. | IOMMU reference checks context lookup, permissions, configured translation stages and specified fault-queue records. | Device/process alias × context-cache hit/miss × invalid descriptor × fault-queue full. |
| CPU23-V008 | Retarget MSIs among harts and guest interrupt files during masking and reassignment. | Interrupt identity oracle checks legal target and no cross-guest delivery; stale context is invalidated as specified. | Hart × guest file × enabled/pending × reassignment ordering. |
| CPU23-V009 | Exercise APLIC source and IMSIC pending/enable/claim transitions through official registers. | RAL prediction checks defined access semantics and interrupt state, including repeated and simultaneous events. | Source mode × priority × claim/complete/read/write side effects × event coincidence. |
| CPU23-V010 | Saturate nested walks, DMA faults, command queues and interrupt traffic together. | Conservation and progress monitors detect lost requests or circular waits under declared downstream fairness. | All queues near full × CPU/DMA/interrupt class × response/error backpressure. |
| CPU23-V011 | Reset devices, guests if supported, and the full platform with outstanding work. | Reset model distinguishes architectural context reset from global reset; late old-epoch effects cannot target new owners. | Reset scope × in-flight DMA/walk/MSI × retained queue memory × context reuse. |
| CPU23-V012 | Mutate a permission intersection, guest tag, invalidation completion, and RAL side-effect prediction. | Translation, isolation, lifecycle and register checkers reject the intended mutation with named requirements. | Each mutant detected; host/guest Linux and direct-device regression evidence attached. |

## Closure and evidence

Trace every implemented H/AIA/IOMMU feature to the exact pinned specification section, RAL/architectural model, scenario and coverage bin. Close identifier reuse, stale-walk and DMA-revocation races. Boot success is integration evidence only; unsupported capabilities must be advertised accurately.

Every row needs a linked executable sequence/property, deterministic replay seed, observed checker result, and achieved functional bins before promotion. Crosses must include reachable corner combinations rather than only individual coverpoints. Unreachable bins need a reviewed configuration or formal justification. Code coverage supplements these requirements and cannot replace them. Inject the listed checker mutations and demonstrate that the expected monitor or scoreboard fails; an always-green test is insufficient.

Run the supported SystemVerilog/UVM subset on the pinned Verilator toolchain in [the common verification guide](../../docs/verification.md). Formal obligations and CDC/RDC analysis require separate evidence when Verilator cannot establish them; label such results pending. Finish with the [assessment gates](../../docs/assessment.md), cumulative Linux/VM workloads appropriate to this stage, and [source/version records](../../docs/sources.md).
