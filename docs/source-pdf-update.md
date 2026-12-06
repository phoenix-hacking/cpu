# Source PDF update and CPU2 obligations

The newly supplied attachment set contains **21 PDFs, totaling 666 pages**. Their bodies align with the complete source reports already used for the curriculum. The audit found **no substantive change to CPU2's architectural or verification requirements**. The attached revised ROB report is byte-for-byte identical to the earlier 30-page PDF; the other exports introduce presentation and extraction differences rather than a new CPU2 design.

This document supplements [source provenance](sources.md), the [previous format audit](source-format-audit.md), and the [canonical architecture map](architecture.md). It does not change the pinned RISC-V specification release in [sources.json](../curriculum/sources.json). [source-pdf-update.json](../curriculum/source-pdf-update.json) records every original PDF's SHA256, byte size, page count, extracted-text hash, previous-reference hash, comparison metrics, inspected pages, and CPU2 requirement mapping. No source PDF or complete extracted report is mirrored in the repository.

## What was compared

All PDF pages were extracted and compared with their previously read full report bodies. The canonical architecture PDF is attachment 22; the top-level architecture report is attachment 12 and corresponds to `Top Level Description.txt`. Attachment 11 corresponds to the separately revised **ROB, Retirement, and Recovery** report, not merely the older deep-research report with a similar title. Its original-PDF SHA256 is `c098bb7fa5127c2aa1cb06702437de435845eee4990a374a62633996851ce4af`.

Raw token comparisons differ because PDF exports render equations and diagrams, repeat table headers, relocate footnotes, append reference cards, and sometimes join hyphenated words. A second screen removes known formatting representations and compares overlapping 21-character alphanumeric windows. All residual baseline spans, including short spans, were reviewed; unmatched PDF text was checked for actual additions. The differences found were export syntax, list/code markers, formula/diagram representation, reference cards, and clipped table content. No substantive report revision was identified by this audit.

The percentages below describe coverage of the normalized prior body by the PDF text. They are an audit aid, **not a claim that every PDF is byte-identical or that every formula was independently rederived**. The complete retained report body remains necessary wherever the export clips text. CPU2-relevant passages were read directly from the actual PDFs, and representative pages were rendered for visual comparison.

| Attachment | Report | Pages | Prior-body coverage | Audit result |
|---|---|---:|---:|---|
| PDF02 | Branch Direction, Target, and Control Prediction in Modern CPUs | 35 | 99.667% | Export clipping identified |
| PDF03 | Decoupled Instruction Fetching and Instruction Prefetching: Evolution, Modern Practice, and Research Frontiers | 28 | 99.922% | Export/layout differences only |
| PDF04 | Decode Fusion and Decoded-Operation Caches: Evolution, Implementations, Performance, Security, and Research Directions | 27 | 99.962% | Export/layout differences only |
| PDF05 | Register Renaming and Physical Register Lifetime — Topic Three | 35 | 99.908% | Export/layout differences only |
| PDF06 | Instruction Scheduling Wake-Up and Select in High-Performance CPUs | 37 | 98.824% | Export clipping identified |
| PDF07 | Physical Register Files, Operand Delivery, and Bypass: The Seventh Topic | 33 | 99.992% | Export/layout differences only |
| PDF08 | Scalar Execution and Address Generation Units: Deep Research Report | 28 | 99.852% | Export/layout differences only |
| PDF09 | Value Prediction and Runahead/Pre-execution | 26 | 99.944% | Export/layout differences only |
| PDF10 | Floating Point, SIMD, Vector, and Matrix Execution: From Numerical Semantics to Modern Matrix Engines | 34 | 99.969% | Export/layout differences only |
| PDF11 | ROB, Retirement, and Recovery | 30 | byte identical | Revised ROB PDF: identical bytes |
| PDF12 | Superscalar Out-of-Order CPU Core: From Foundations to the 2023–2026 Research Frontier | 34 | 100.000% | Export/layout differences only |
| PDF13 | SMT and Heterogeneous-Core Resource Allocation: Fundamentals, Evolution, Commercial State of the Art, and an Implementation Roadmap | 34 | 99.864% | Export/layout differences only |
| PDF14 | Memory Dependence Prediction and Load–Store Queues in Out-of-Order Processors | 33 | 99.905% | Export/layout differences only |
| PDF15 | L1 Data Cache and Miss Handling: Fundamentals, Evolution, State of the Art, and an Implementation Roadmap | 31 | 99.843% | Export/layout differences only |
| PDF16 | Irregular-Memory Data Prefetching: Foundations, Evolution, Modern CPU State of the Art, and an Implementation Roadmap | 40 | 99.616% | Export clipping identified |
| PDF17 | Address Translation and Virtual Memory: Architecture, History, State of the Art, and an Implementation Roadmap | 28 | 99.984% | Export/layout differences only |
| PDF18 | L2/LLC Replacement, Admission, and Capacity Allocation: Architecture, State of the Art, and Implementation Roadmap | 31 | 99.951% | Export/layout differences only |
| PDF19 | Memory Consistency, Atomics, and Synchronization | 30 | 99.913% | Export/layout differences only |
| PDF20 | Cache Coherence and Directory Scalability: From Snooping Buses to Scalable Coherent Fabrics | 26 | 99.814% | Export clipping identified |
| PDF21 | On-Chip Networks and Interconnects: Architecture, State of the Art, Research Frontiers, and an Implementation Roadmap | 28 | 99.986% | Export/layout differences only |
| PDF22 | Comprehensive Architecture Map for the 28-CPU RISC-V SystemVerilog Curriculum | 38 | 99.767% | Export clipping identified |

## Export defects that matter when reading the sources

Some wide tables exceed the PDF page width. The right edge is visibly clipped in the branch comparison table (**PDF02, p. 12**), the scheduler comparison table (**PDF06, p. 21**), and later canonical architecture tables (**PDF22, p. 21**). The canonical export therefore drops suffixes of some module names and interface descriptions. Those fragments must not replace the complete names in the curriculum. Residual comparisons also identify clipped table descriptions in the irregular-prefetch and coherence exports.

The **CPU2 architecture row on PDF22 p. 5 and verification row on p. 8 are intact**. They agree with the recovered source body. The top-level report contains literal HTML break markup in some rendered table cells, visible on **PDF12 p. 5**; that is presentation syntax. Small rendered diagrams and reordered equation glyphs explain additional raw extraction differences. The revised ROB PDF's equations, retirement table and recovery examples were checked on representative pages, including **pp. 7, 12 and 25**.

These observations change how the source should be read, not CPU2's ISA. The added PDFs also do not replace earlier sources absent from this attachment set, including the full MICROARCH guide, DRAM-controller report and workload-specialization report. Research forecasts, vendor claims, and source release dates still require their original evidence classification.

## CPU2 requirements confirmed by the actual PDFs

The canonical map places CPU2 at a five-stage scalar pipeline with forwarding, interlocks, redirect/flush control, outstanding-request tracking and precise fault provenance. It retains CPU1's bare-machine architectural contract. It does not require a ROB, renaming, an operating system, caches, or an advanced branch predictor at this stage. Those mechanisms have later curriculum entries. The wider architecture report motivates their eventual separation into interacting mechanisms, rather than forcing them into this first pipeline. **Anchors: PDF22 pp. 5, 8; PDF12 p. 1.**

| Obligation | Concrete CPU2 consequence | Source anchor | Existing verification IDs |
|---|---|---|---|
| Validity and transfer ownership | A stall holds a live bundle; a bubble is absent work; a kill invalidates the canceled instruction. Carry PC, encoding, operand identity, destination and error provenance through the stages. | PDF22 pp. 5, 8 | CPU02-V001, V009, V011 |
| Correct operand selection | Select the youngest eligible older producer. A load address is not load data. Independently handle ALU inputs, branch/JALR inputs, store address and store data. An unavailable value requires an interlock. | PDF22 pp. 5, 8; PDF06 p. 21 | CPU02-V001–V004, V010 |
| Age-aware recovery | An older fault overrides a younger redirect; canceled work cannot survive merely because its stage is stalled. Define whether each recovery event retains or replays its triggering instruction. | PDF11 pp. 11–12, 25; PDF22 p. 8 | CPU02-V005–V007 |
| Late-response safety | An accepted fetch/data request retains ownership until its response is consumed or explicitly discarded. Redirecting the fetch PC does not cancel an accepted transaction. Reset needs a drain or generation contract with the memory environment. | PDF11 pp. 7, 24–25; PDF22 p. 5 | CPU02-V008, V012 |
| Precise architectural boundary | Retirement accepts a legal scalar prefix. A younger store must not become irreversible while an older fault can invalidate it. If accepted stores are buffered, a younger flush must not discard their remaining obligations. | PDF11 pp. 2–3, 7, 24–25 | CPU02-V004–V006, V011 |
| Progress and measurement | State eventual-response/fairness assumptions, check conservation of accepted work, and measure branch/load-use stalls and occupancy. Passing terminating programs alone does not establish progress. | PDF11 pp. 24–25; PDF22 p. 8 | CPU02-V007–V009, V011–V012 |

The branch report separates prediction **accuracy, latency and bandwidth**, and explains why speculative predictor history needs recovery. A CPU2 implementation with sequential/predict-fallthrough fetch need not add speculative global-history state. If a predictor is later added as an experiment, its update and restoration contract must be verified separately. Recovery latency should be measured from resolution through useful target retirement, rather than inferred solely from the label “five stages.” **Anchors: PDF02 pp. 4–5.**

The revised ROB report is especially useful even before CPU2 contains a ROB: it distinguishes execution, completion, validation, architectural acceptance, and external visibility; warns about late completions after identity reuse; and separates recovery boundaries. Apply those invariants to pipeline registers and outstanding request slots. Do not import its speculative-map and free-list mechanisms into a stage that does not yet have them. **Anchors: PDF11 pp. 2–3, 7, 11–12, 24–25.**

## What this audit establishes

The actual PDF attachments confirm the existing [CPU2 lesson](../cores/cpu02/README.md) and [CPU2 verification plan](../cores/cpu02/verification.md). The source update creates no new instruction or privilege requirement and no reason to skip the dependency, backpressure, precise-fault or stale-response cases already planned. It supplies attachment hashes, page anchors and a record of export defects so later source updates can be compared reproducibly.

This is source review evidence. Implementation correctness, executed test coverage, mutation detection and timing results are established separately by the [verification workflow](verification.md) and its recorded results.
