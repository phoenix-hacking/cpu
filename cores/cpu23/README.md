# CPU23 — Virtualized server platform

**CPU23 has a standalone RTL implementation and executable tests.** Read the [contract](contract.md), [wave plan](wave-plan.md) and [measured results](validation.md) before using it. Run `make report CPU=23` from the repository root to validate the archived results or `make test CPU=23` to execute the fast regressions. The Linux experiment uses a small, fixed-configuration HS monitor and a kernel-only VS driver.

## Why a guest needs more than a second page table

CPU23 adds the RISC-V H extension, two-stage translation, virtual interrupt facilities, and protected device access to the inherited coherent NUMA platform. The normative contracts come from the [H extension](https://docs.riscv.org/reference/isa/priv/hypervisor.html), [AIA 1.0](https://docs.riscv.org/reference/aia/v1.0/intro.html), and the pinned [IOMMU specification](https://docs.riscv.org/reference/iommu/v20260222/iommu_intro.html). Copy their architectural register, fault, and invalidation rules into versioned requirements; do not invent a convenient interface and label it compatible.

M-mode firmware provides the selected SBI services, an HS-mode host manages virtual machines, and VS-mode guests can run Linux. Guest-visible supervisor state is distinct from host state. A guest virtual address first undergoes VS-stage translation to a guest physical address, then G-stage translation to a supervisor physical address. Accesses used to read guest page tables also need the applicable G-stage treatment. This nesting is why a single guest memory operation can generate many dependent memory requests.

## Follow revocation across CPU and device caches

Guest G maps a buffer and submits a DMA descriptor. CPU nested TLBs and the IOMMU may cache different translations and permissions for that buffer. The host later revokes the mapping and plans to reuse its physical page for another guest. Merely modifying a page-table entry does not complete revocation: old translations, outstanding walks, and accepted DMA requests may remain live.

Give each cache the identity required by its architecture: host/guest stage, ASID or VMID where applicable, device/process context, GSCID where specified, and an implementation generation for outstanding work. The CPU's `HFENCE` operations and the IOMMU's command/completion mechanism are different interfaces. Software must perform the required invalidations and observe their defined completion and ordering guarantees before reuse. A late walker must not repopulate a revoked entry. An accepted write must either finish under the old ownership contract before reuse or be canceled with a defined outcome; silently redirecting it into the next guest is forbidden.

Test the fault path as carefully as the success path. A VS-stage permission failure, a G-stage failure while translating a guest access, and a G-stage failure during a guest page-table access require the appropriate distinct architectural reporting. Trap destination, cause, address information, and guest state come from the pinned specification. Do not reduce them all to an ordinary host page fault.

## Build interrupts and protection together

Implement `hypervisor_csr`, `gstage_mmu`, and `nested_tlb` first, with a SystemVerilog architectural reference model for state transitions and translation. Add `imsic` and `aplic` according to the selected AIA configuration. An MSI targets an interrupt file belonging to a particular hart/privilege/guest context; target selection and pending/enable/claim behavior must remain correct during reassignment and masking.

Build `iommu`, `dcache_context`, `iotlb`, and `invq` with the official MMIO registers and memory-resident queues. A UVM register model predicts architectural side effects, including write-one-to-clear and queue-index behavior where specified; it is not merely a list of addresses. Device and process identity accompany every request through translation and fault reporting. ATS/PRI are concepts to study and optional capabilities to implement explicitly, not features implied by the presence of an IOMMU.

Use coordinated virtual sequences for host fences, guest accesses, DMA, interrupts, and queue backpressure. A passive end-to-end monitor retains full identity through every level. Share no translation entry simply because two guests use the same numerical virtual address. Preserve CPU18–22 coherence and RVWMO behavior for translated accesses.

## Experiment and exit gate

Measure guest/host transition cost, nested-TLB hit rates, walk amplification, interrupt latency, DMA translation latency, invalidation completion time, and queue occupancy. Compare small versus huge pages, nested-TLB organizations, and batched versus individual invalidation under fixed semantics. Include identifier reuse and a device issuing writes continuously during revocation. A fast steady-state DMA path is insufficient if revocation never completes.

The software milestone is a pinned KVM-class host/guest boot and driver workload appropriate to the implemented configuration, with firmware, kernel, and device model versions recorded. It follows register/translation/interrupt verification. Require negative tests for forbidden DMA, wrong-guest MSIs, stale VMID/context reuse, malformed commands, and queue overflow. Guest boot is evidence of integration, not proof of isolation.

Exit only after every implemented normative requirement maps to an executable scenario or property, the RAL model agrees with observed side effects, and both CPU and device revocation paths pass adversarial races. Unsupported AIA/IOMMU options stay explicit in the configuration manifest and capability registers.

## Evidence and assessment

Use the [source inventory](../../docs/sources.md) to distinguish normative specifications, research proposals, vendor disclosures, and measured inference. Complete the [stage verification plan](verification.md), [cumulative verification contract](../../docs/verification.md), [UVM workflow](../../docs/uvm.md), and [assessment gates](../../docs/assessment.md). Historical comparisons are mechanisms to study; this remains a RISC-V implementation.
