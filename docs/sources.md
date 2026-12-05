# Source guide and technology map

The curriculum uses the project's **Comprehensive Architecture Map for the 28-CPU RISC-V SystemVerilog Curriculum** as its sequence authority. Its 28 stages are preserved. The top-level description and topic reports explain the underlying mechanisms and their historical development. Normative instruction behavior comes from the RISC-V specifications; simulator behavior comes from the pinned tool documentation and executable checks.

The complete available report bodies were read, including the 278-page extracted text of Agner Fog's `MICROARCH.pdf`. The source manifest records titles, extracted-text hashes, sizes, and the stages they inform. Format audits distinguish full reports from duplicate exports and heading-only web archives. Original third-party reports and PDFs are not copied into the public repository.

## Evidence categories

| Category | What it can support | How the course uses it |
|---|---|---|
| Normative ISA/platform specification | Required observable behavior for the chosen version/configuration | Instructions, traps, memory ordering, vector state, privilege |
| Vendor architectural disclosure | Features explicitly documented for that product/IP | Carefully scoped implementation examples |
| Measured or reverse-engineered behavior | Observations for a particular test, device, and environment | A hypothesis and an experiment, not an ISA guarantee |
| Historical paper | A mechanism and its original evaluation | Motivation, implementation tradeoffs, reproducible small experiments |
| Research proposal | A possible design and results under stated assumptions | Optional hypotheses, ablations, and limits |
| Course design choice | A teachable configuration or interface | Explicit local contract and matching tests |

A patent describes an embodiment, not proof that a named commercial processor implements it. A research report's forecast is not a product specification. A reported speedup belongs to its baseline, workload, and configuration; it is not a target this RTL has already achieved.

## How the sources shape the course

| Source/topic | Main stages | Teaching contribution |
|---|---|---|
| Comprehensive architecture map | 1–28 | Exact sequence and cumulative scope |
| Top-level OoO architecture description | 1–28 | Component taxonomy and connections across subsystems |
| Agner Fog, microarchitecture | 2–14, 17, 20, 24, 27 | Historical comparisons, resource limits, measurement cautions |
| Branch direction/target/control prediction | 2, 7, 12, 13, 27 | Prediction state, aliasing, redirects, recovery |
| Decoupled fetch and instruction prefetch | 3, 12, 13, 20, 27 | Fetch queues, lookahead, bandwidth, wrong-path work |
| Decode, fusion, decoded-operation caches | 3, 12, 13, 27 | Avoid repeated decode while retaining architectural boundaries |
| Register renaming and lifetime | 10, 14, 15, 17, 27 | Remove false dependencies; reclaim state safely |
| ROB, retirement, recovery, including revised exports | 8–15, 17, 26, 27 | Precise state, commitment, rollback, ownership |
| Scheduling, wakeup, select | 8, 9, 14, 17, 27 | Dynamic readiness and scalable selection |
| Physical register files and bypass | 10, 14, 16, 17, 27 | Ports, banks, operand transport, timing cost |
| Scalar execution and AGUs | 1, 3, 7, 14, 24, 27 | Arithmetic semantics, latency, address generation |
| Memory dependence and LSQs | 9, 11, 15, 17, 27 | Byte forwarding, disambiguation, violation recovery |
| L1D and miss handling | 3, 11, 20, 27 | Blocking/nonblocking progression and MSHR identity |
| Address translation and virtual memory | 5, 11, 20, 23, 25 | TLBs, page walks, permission and invalidation |
| Irregular-memory prefetching | 20, 21, 27, 28 | Useful lookahead, timeliness, pollution, dependent addresses |
| L2/LLC replacement, admission, capacity | 18, 20, 22, 25 | Reuse prediction, partitioning, interference |
| Consistency, atomics, synchronization | 6, 11, 17, 18, 22–25 | Coherence versus ordering; independent allowed-outcome checking |
| Coherence and directory scalability | 6, 18, 19, 22, 25, 26 | Single-writer ownership, transients, sharer tracking |
| On-chip networks | 6, 18, 19, 22, 25 | Routing, credits, virtual channels, dependency cycles |
| DRAM controllers and scheduling | 21, 22, 24, 25, 28 | Legal commands, row locality, refresh, fairness, latency tails |
| Floating point, SIMD, vector, matrix | 5, 16, 17, 24, 27, 28 | Bit-exact numerical contracts and parallel execution |
| SMT and heterogeneous allocation | 17, 24, 27, 28 | Resource sharing, fairness, compatible migration |
| Value prediction and runahead | 15, 27, 28 | Prediction validation and noncommitting pre-execution |
| Workload-specialized agentic-codebase architecture | 28 | Characterize actual work before choosing specialization |

The [history guide](history.md) explains the evolution, while [memory and recovery](memory-and-recovery.md) connects ownership and lifetime across apparently different structures. Each lesson includes primary reading links relevant to its mechanism.

## Adaptations and corrections

The supplied reports sometimes propose software simulators, C++ reference models, Chisel, x86-specific designs, or broad research staffing plans. The user's project constraint takes precedence: authored hardware and behavioral verification models in this repository are SystemVerilog. Papers and software tools remain references; their implementation language is not a course requirement.

The workload-specialization report's proposed ISA, package scale, power envelope, and commercial comparisons are not adopted as delivered CPU28 specifications. CPU28 is a RISC-V research experiment whose mechanisms must earn their place through measurement.

The original ROB report uses a generic divide-by-zero exception example. RISC-V integer M-extension division instead specifies results; the lessons use actual RISC-V faults for precise-exception exercises. Likewise, FP exception flags must not be confused with mandatory processor traps.

`MICROARCH.pdf` contains material from different historical periods. Read a claim in its generation-specific context. Older predictions and newer chapters need not describe the same design or time horizon. The course uses stable mechanisms and carefully scoped comparisons, not every forecast as a present-day fact.

The topic-named `.webarchive` files contain headings rather than complete research text. Their subjects were matched to the separate full report bodies. They are not cited as if they contained missing technical material. The [format audit](source-format-audit.md) records this distinction and the ROB export comparison.

## Reproducible references

The [source manifest](../curriculum/sources.json) hashes extracted text so that a future revision can identify which source changed. The RISC-V baseline is pinned to release `20250508`, resolved commit `584390d9d872835b1bc45ab9ea946b56db3ad485`. A version-looking documentation URL can redirect to newer content, so immutable source revisions are preferable when comparing a specification change.

Useful primary entry points are the [RISC-V ISA source](https://github.com/riscv/riscv-isa-manual/tree/584390d9d872835b1bc45ab9ea946b56db3ad485), [RISC-V published specifications](https://docs.riscv.org/), [Accellera UVM release](https://accellera.org/downloads/standards/uvm), [Verilator documentation](https://verilator.org/guide/latest/), and [Agner Fog's microarchitecture manual](https://www.agner.org/optimize/microarchitecture.pdf). Tool release hashes and provenance are in [toolchain.md](toolchain.md).

Reading a source does not validate every claim in it. When a future lab depends on a new extension, a named vendor feature, or a quantitative research result, check the primary source, record the exact scope, and add the corresponding contract and test delta.
