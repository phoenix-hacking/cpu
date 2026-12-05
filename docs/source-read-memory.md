# Source review ledger: memory and recovery

The six supplied report bodies below were read in full on 2026-12-05 to prepare [Memory, speculation, and recovery](memory-and-recovery.md) and to qualify the curriculum's later verification requirements. These are source identifiers, not files distributed with this repository. The extracted Markdown snapshots preserve the reports' text; the hashes identify the exact reviewed versions.

Line counts include the last unterminated line. Reading coverage includes that final line in every report. The irregular-prefetch report's lines 185–270 were reread after an output truncation; NoC lines 231–460 were reread in smaller batches after a truncation. No missing range is being counted as reviewed.

Reading these reports establishes what the supplied sources say. It does not independently validate their embedded citations, vendor claims, forecasts, benchmark percentages, or implementation estimates. Their original generated citation tokens are not reusable bibliographic references. The companion uses stable mechanism explanations, explicitly chosen curriculum experiments, and the canonical stage numbering; current specification details must be checked against the pinned architectural references used by each stage.

## L1D

- **Title:** *L1 Data Cache and Miss Handling: Fundamentals, Evolution, State of the Art, and an Implementation Roadmap*
- **Snapshot:** `l1-data-cache-and-miss-handling-fundamentals-evolution-state-of-the-art-and-an-implementat.md`
- **Bytes / lines:** 68,480 / 1,080.
- **Read coverage:** 1–1,080, complete body including conclusion.
- **SHA-256:** `a255fbb186cc0cf9efc554417277c25ab5e0df9f91c4874f3ca34a3c20a96967`
- **Used for:** blocking-to-nonblocking progression; miss merging; separate writeback/refill ownership; beat validity; stale response protection; occupancy and bandwidth measurements; demand/probe/walker progress.
- **Qualification:** generic fill buffers and MSHRs are not automatically interchangeable. Commercial configuration examples and reported research gains are not targets or measured results for these cores.

## Translation

- **Title:** *Address Translation and Virtual Memory: Architecture, History, State of the Art, and an Implementation Roadmap*
- **Snapshot:** `address-translation-and-virtual-memory-architecture-history-state-of-the-art-and-an-implem.md`
- **Bytes / lines:** 69,346 / 676.
- **Read coverage:** 1–676, including final primary-reading paragraph.
- **SHA-256:** `62fe9e414e848d34a6c0b06070fde620eb85a0306a9b233d6e0b917d3e464b89`
- **Used for:** TLB permission/context state; walk references; invalidation and identifier lifetimes; stale refill suppression; page reuse after shootdown; translation/memory resource cycles; later nested translation.
- **Qualification:** CPU5 follows Sv39 and its selected architectural rules. The source's generic suggestions for custom page-table formats and simulator stacks do not replace that contract or the project's SystemVerilog requirement.

## Prefetch

- **Title:** *Irregular-Memory Data Prefetching: Foundations, Evolution, Modern CPU State of the Art, and an Implementation Roadmap*
- **Snapshot:** `irregular-memory-data-prefetching-foundations-evolution-modern-cpu-state-of-the-art-and-an.md`
- **Bytes / lines:** 79,690 / 1,367.
- **Read coverage:** 1–1,367, with 185–270 reread to cover truncated output.
- **SHA-256:** `6bfec10d528e593a4fbf51f50df6b79925c9fb76fe36609d96f678d6744b99a8`
- **Used for:** index-to-target versus serial pointer dependencies; bounded producer/consumer lookahead; prediction, eligibility, admission and placement as separate decisions; timeliness/pollution/resource feedback; permission and device-region boundaries.
- **Qualification:** accuracy is insufficient as the objective. Vendor data-dependent-prefetch disclosures, research speedups, and proposed storage budgets require their own evidence before being made project claims. No C++/Python/Chisel behavioral implementation is adopted.

## ROB

- **Title:** *ROB Retirement and Recovery in Out-of-Order Processors*
- **Snapshot:** `rob-retirement-and-recovery-in-out-of-order-processors.md`
- **Bytes / lines:** 78,301 / 1,057.
- **Read coverage:** 1–1,057, including historical references and final conclusion.
- **SHA-256:** `4fd07164659d057f8d41b2c3a7e14a87b9da8f3868877b0eb0e6ebeb868d7da4`
- **Used for:** completion/retirement/visibility distinctions; precise prefixes; exception versus branch recovery; generation-tagged completions; ownership across maps, checkpoints, free lists, queues and register lifetimes; equal-budget window studies.
- **Qualification:** this is the original report, distinct from the separately reviewed revised `ROB_Retirement_Recovery.md`. Generic divide-by-zero exception examples are unsuitable for RISC-V integer M-extension tests. Safe physical-register release requires accounting for surviving references, checkpoints and delayed producers, beyond a check of two rename maps. Tomasulo's original dynamic scheduling should not be credited with the later complete precise speculative ROB mechanism.

## NoC

- **Title:** *On-Chip Networks and Interconnects: Architecture, State of the Art, Research Frontiers, and an Implementation Roadmap*
- **Snapshot:** `on-chip-networks-and-interconnects-architecture-state-of-the-art-research-frontiers-and-an.md`
- **Bytes / lines:** 68,831 / 685.
- **Read coverage:** 1–685; 231–460 reread in successful smaller output batches.
- **SHA-256:** `cff2e2f327d88f289d9f2f827dc069e1735c30135961dfdade567e36a656485a`
- **Used for:** topology versus coherence versus memory-order semantics; virtual-channel/credit ownership; routing and protocol dependency cycles; reserved progress paths; fairness; traffic locality, tail latency, physical link delay and chiplet boundaries.
- **Qualification:** an escape channel requires a valid routing/protocol argument; naming one is not a proof. Current vendor product and packaging assertions, especially the source's Apple M5 Ultra/M6 examples, were not independently verified and are excluded from factual curriculum claims. The roadmap's staffing, budget and timing estimates are not project commitments.

## LLC

- **Title:** *L2/LLC Replacement, Admission, and Capacity Allocation: Architecture, State of the Art, and Implementation Roadmap*
- **Snapshot:** `l2-llc-replacement-admission-and-capacity-allocation-architecture-state-of-the-art-and-imp.md`
- **Bytes / lines:** 73,257 / 802.
- **Read coverage:** 1–802, including validation, schedules, risks and final conclusion.
- **SHA-256:** `a9e456014bb3421e820b724735195ac8ff00b7e7e658796b6a13cedd569d845a`
- **Used for:** admission/replacement/allocation separation; PLRU and RRIP baselines; sampled adaptation; legal victim masks; directory/data separation; concurrent fills; utility and prefetch feedback; throughput/fairness tradeoffs.
- **Qualification:** CAT/MPAM-like allocation controls do not identify a vendor's private replacement algorithm. Research policies are not claimed as commercial implementations. Quantitative gains and current benchmark-suite statements remain unverified source assertions. Differential policy models and agents for this curriculum remain SystemVerilog.

## Review outcome

Across all six reports, the adopted teaching thread is an explicit lifecycle: allocate identity, establish permission and ownership, issue work, accept or invalidate completion, authorize architectural visibility, and release resources only when old references cannot act. CPU3 introduces it in caches; CPU5 in translations; CPU8–11 in dynamic execution; CPU15 in lookahead; CPU18–20 in shared memory systems; CPU27 in capacity and lifetime experiments. Each later stage needs its stated tests and measured evidence before its implementation status can advance.
