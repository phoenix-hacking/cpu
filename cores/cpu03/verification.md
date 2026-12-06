# CPU3 verification plan

**Status:** RTL and executable standalone, unit and UVM suites implemented; complete graduation and verification closure remain open. See [executed-scenario mapping](verification/tests.md) and [validation evidence](validation.md). [Lesson](README.md). Inherit [CPU2](../cpu02/verification.md) and its CPU1 obligations; extend the independent SV ISA model for M/C and instruction synchronization.

## Environment

The [SV/UVM environment](../../docs/uvm.md) adds line-memory agents, cache-state monitors, randomized refill/writeback backpressure, independent compressed-instruction decoding, and bit-vector multiply/divide reference functions. Track architectural byte contents separately from the location of dirty data. A cache hit is not itself a correctness oracle. Follow the common [verification policy](../../docs/verification.md).

| ID | Stimulus and required behavior | Checker / assertion or formal obligation | Coverage |
|---|---|---|---|
| CPU03-V001 | Sweep multiply variants across signed extrema and values with distinct high/low products. | Independently compute extended-width signed/unsigned product and select the specified half. | MUL/MULH/MULHSU/MULHU × operand-sign pair × high-half nonzero. |
| CPU03-V002 | Divide/remainder random pairs, zero divisors, minimum-signed divided by minus one, and magnitude boundaries. | SV bit-vector oracle checks quotient/remainder and specified exceptional results without host arithmetic traps. | DIV/DIVU/REM/REMU × zero/overflow/ordinary × result sign. |
| CPU03-V003 | Abort or reset a busy multiply/divide; allow its old completion to arrive after unit reuse where supported. | Generation and completion ledger; killed results never write or retire and survivors complete once. | Operation × execution age × kill/reset × output backpressure. |
| CPU03-V004 | Enumerate implemented compressed encodings and reserved forms; mix 16-/32-bit instructions at every fetch offset. | Independent decompressor/ISA decoder preserves architectural PC and length; illegal forms trap precisely. | Compressed family × legal/reserved × register restrictions × offset. |
| CPU03-V005 | Split a 32-bit instruction across line/page-fetch boundaries; fault or stall the second half. | Aligner scoreboard assembles only matching consecutive bytes and attributes faults to the original instruction. | First-half offset × second response order/delay/error × redirect. |
| CPU03-V006 | Alternate addresses sharing an index but different tags; include clean and dirty victims. | Memory-value model and cache permission checker verify exact tag match and correct victim address. | I/D cache × tag conflict × clean/dirty × replacement choice. |
| CPU03-V007 | Delay dirty writeback while refilling the replacement line; interleave another request. | Victim identity/data remain stable until accepted; no overwrite before its obligation is preserved. | Writeback delay × refill delay × subsequent hit/miss × dirty mask. |
| CPU03-V008 | Stores modify selected bytes of a cached line, followed by loads and eviction/reload. | Per-byte reference proves masked update and persistence across writeback. | Store width/lane × load width × line boundary × hit/miss. |
| CPU03-V009 | Inject refill and writeback errors with partial beat delivery. | No partially received line becomes a successful valid hit; fault/retry policy retains dirty data or reports defined failure. | Error beat × I/D × victim dirty × trap/retry outcome. |
| CPU03-V010 | Modify executable bytes, synchronize with FENCE.I, then execute; race fence against outstanding old refill. | Code-version monitor and ISA model prohibit old executable bytes after synchronization completes. | Modified halfword/word × cached/buffered/in-flight representation × fence timing. |
| CPU03-V011 | Issue accesses to uncached side-effect devices adjacent to cached ranges. | Bus scoreboard checks attributes, no cache allocation for prohibited regions, and exactly-once device effects. | Read/write × region boundary × wait/error × neighboring cache hit. |
| CPU03-V012 | Fill caches, reset in each miss/writeback state, and restart with changed memory contents. | Cold-reset invalidation and external-memory contract prevent stale hits or duplicate dirty writes. | Cache state × outstanding channel × reset duration × post-reset address reuse. |

## Adversarial campaign and proof targets

The executable baseline uses direct-mapped 16-byte lines, with the unit suite reducing the line count to force conflicts. Small associative caches remain a further implementation exercise. Do not test caches only with a working set that fits. Independently randomize refill-beat timing and writeback acceptance, while respecting the declared bus protocol. Cross compressed boundary assembly with cache misses and redirects; cross iterative M completion with memory stalls and reset.

Prove tag validity, refill completeness, dirty-victim preservation, and byte-mask conservation on reduced line/way configurations. If the implementation does not support burst interleaving, constrain that explicitly rather than presenting unsupported interleaving as a DUT failure. Fairness assumptions belong in proof evidence.

Graduation requires inherited architectural suites, all implemented M/C forms, cache/error/fence mandatory bins, and controlled checker-negative failures for a bad compressed length and stale refill installation. Record functional/code/assertion coverage separately and follow [assessment](../../docs/assessment.md). Performance measurements must use the same memory contents and latency contract. The lesson's official ISA links and [sources](../../docs/sources.md) define scope; these tests are not a claim of third-party compliance certification.
