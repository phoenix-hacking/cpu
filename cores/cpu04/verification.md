# CPU4 verification plan

**Status:** RTL and executable standalone, unit and UVM suites implemented; complete graduation and verification closure remain open. See [executed-scenario mapping](verification/tests.md) and [validation evidence](validation.md). [Lesson](README.md). Inherit [CPU3](../cpu03/verification.md), updating CPU1's teaching trap interface to the chosen machine-privilege contract.

## Environment

Use SV UVM agents for memory, interrupts, timer, UART/GPIO, DMA, and the selected debug interface. The implemented privileged-instruction checker uses an independent trap/CSR state model. A UVM CSR register abstraction layer for legal accesses and side effects remains a future graduation target. Passive bus monitoring is essential: a faulting store that leaves the register signature unchanged can still corrupt a device. Shared [UVM](../../docs/uvm.md) and [verification](../../docs/verification.md) rules apply.

| ID | Stimulus and required behavior | Checker / assertion or formal obligation | Coverage |
|---|---|---|---|
| CPU04-V001 | Exercise CSRRW/CSRRS/CSRRC and immediate forms, zero operands, read-only fields, and unsupported addresses. | Independent CSR semantics/WARL model verifies access suppression, masks, old-value return, and illegal-access traps. | Form × read/write suppression × CSR privilege/type × field value class. |
| CPU04-V002 | Cause synchronous exceptions from M and U modes with older writes and younger stores. | Check `mepc`, `mcause`, defined `mtval`, status-stack fields, trap target, and no younger side effects. | Cause × origin mode × mtvec mode × pipeline occupancy. |
| CPU04-V003 | Execute MRET after nested software-managed trap state; attempt privileged instructions from U mode. | Privilege state model checks return mode/interrupt enable and forbidden instruction behavior. | Previous-mode field × interrupt state × valid/illegal return. |
| CPU04-V004 | Configure PMP TOR/NAPOT/NA4 where supported; probe each range edge with all access widths. | Independent range/permission evaluator verifies every byte of a permitted access and fault atomicity. | Address mode × R/W/X × privilege × boundary/straddle. |
| CPU04-V005 | Overlap PMP regions, set lock bits, modify addresses/configuration, and access from M/U. | Lowest-numbered matching-entry and lock-rule checker; protected writes never appear externally. | Match multiplicity × entry priority × lock × origin mode. |
| CPU04-V006 | Assert timer, software, and external interrupt sources with enable/pending changes around instruction completion. | Interrupt arbiter oracle checks documented priority and legal architectural entry boundary, without duplicate acceptance. | Source × enable/global-enable × mode × coincident synchronous fault. |
| CPU04-V007 | Reprogram timer compare around counter rollover and multiword accesses on RV32; vary access order. | Timer model checks specified register-access semantics and interrupt level changes; no assumed atomic 64-bit write. | Counter boundary × high/low write order × compare relation. |
| CPU04-V008 | Poll and interrupt-drive UART/GPIO with delayed bus responses, FIFO boundaries, and read-clear/write-one-clear fields. | Device scoreboard checks exactly-once side effects, FIFO ordering, and register semantics under repeated polls. | Device operation × empty/full/normal × wait/error × interrupt transition. |
| CPU04-V009 | DMA reads/writes cached and uncached shared buffers while CPU changes ownership according to the chosen policy. | Byte-memory and ownership model checks the explicit coherent/noncoherent contract; stale-cache behavior is not silently ignored. | Direction × cache residency/dirty × maintenance/order sequence. |
| CPU04-V010 | Have DMA target a CPU-PMP-protected range and bus-error region. | Separate bus-firewall policy checker: CPU PMP is not falsely assumed to constrain DMA; implemented permissions enforced at actual boundary. | Master × region × allowed/denied × error response. |
| CPU04-V011 | Halt/resume or single-step at supported boundaries, including pending interrupts and outstanding memory. | Debug contract model verifies architectural state/PC and device effects; unsupported debug behavior remains explicitly excluded. | Halt entry cause × instruction class × outstanding transaction × resume. |
| CPU04-V012 | Reset individual supported domains during timer/DMA/bus activity and cold-reset the SoC. | Domain-ownership checker prevents ghost requests and duplicate effects; reset defaults match documented CSR/device values. | Reset domain × active master × accepted/pending × interrupt state. |

## Recovery and closure

Schedule interrupts independently of memory response timing and instruction retirement. Cross protection faults with cache hits and misses, and with M-mode versus U-mode execution. Program PMP through real CSR accesses rather than backdoor pokes for end-to-end tests; use backdoor initialization only in explicitly isolated unit tests.

Formal targets include no forbidden CPU access leaving the protection boundary, monotonic lock behavior until reset, precise trap-state transitions, and stable bus requests under backpressure. Progress properties assume fair slave responses and an explicit interrupt service policy. Exercise antecedents and include reset-exit covers.

Graduate after inherited regressions, mandatory access/interrupt/device bins, and a supervisor demonstration of protected user execution and deliberate faults. Demonstrate checker rejection of a denied store that was accidentally issued and a duplicated MMIO access. Follow [assessment](../../docs/assessment.md), with policy/parameter/version evidence and [source provenance](../../docs/sources.md). A serial-console demo alone does not close privilege, protection, or DMA verification.
