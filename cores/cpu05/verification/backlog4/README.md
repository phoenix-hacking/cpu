# CPU05 fourth-batch executable verification

This batch addresses the unchanged original CPU05 requirements V005, V007,
V012–V017, V019, G002, G005 and G006. It does not change production RTL or
claim V006, V018, G004 or G007–G009. The original requirement titles and
interaction statements remain authoritative.

## Executed finite matrices

| Group | Defined cells per complete run | Independent check |
|---|---:|---|
| ordering | 16,384 | Four RAM/device predecessor kinds × four successor kinds × four aq/rl encodings × all 16 FENCE predecessor masks × all 16 successor masks. Three accepted/completed/retired memory events form an independently parsed order graph; byte memory and MMIO writes are checked independently of the DUT. |
| rounding | 420 | S/D × sign × exact/even-tie/odd-tie/below/above/overflow/underflow × five modes × static/dynamic × applicable valid/invalid S boxing. Exact powers of two and adjacent representations give an analytic oracle. |
| dynamic_frm | 150 | Actual core CSR writes cover every old/new frm pair, both signs and precisions and valid/invalid S boxing; results, accrued flags and CSR readback are independently checked. |
| fence | 384 | Four encoded scope classes × hit/held-hit plus SEND/WAIT at all three walk levels × global/non-global × PTE update/ASID change/root change × I/D request. Stale accepted responses are drained and exactly one epoch restart is required. |
| sfence_encoding | 8 | The actual production core decodes all four rs1/rs2 scope combinations in S and M modes. |
| page | 48 | Three leaf levels × first/last boundary × instruction length class × aligned/misaligned PPN class × I/D. Separate next-page translations are checked against explicit physical mappings. |
| fetch_boundary | 25 | Actual S-mode 16/32-bit instructions at first/last bytes, 32-bit crossing instructions, and malformed superpages at each applicable leaf level. The core oracle independently fetches and assembles bytes through its own page-table walk. |
| ptw_delay | 24 | I/D × zero/seven/31-cycle endpoint delay × no error or error at each level. Exact walk length, access cause and single-walker saturation are checked. |
| ptw_cache | 24 | Production core+MMU+L2: I/D requester × ordinary/clean/dirty conflicting cache line × no error or physical error at each PTE level. Dirty cases must actually emit a writeback. |
| selfmod | 16 | Same VA/synonym × retained/remapped PA × retained/revoked X permission × immediate/delayed accepted old fetch. S-mode stores, SFENCE.VMA and FENCE.I precede re-execution. Result bytes or precise fetch fault are independently checked. |
| cache | 117 | Instruction/data/PTW-shaped request × invalid/clean/dirty victim × hit/miss × reachable refill/writeback beat error × request/response backpressure. Failed operations are retried and every authoritative byte is checked on flush. |
| busy_interrupt | 108 | Divide/FP/atomic/PTW/load × timer/external × reachable synchronous fault coincidence × U/S/M × two actual live completion phases. A synchronous fault must win; otherwise the older operation retires before interrupt entry. |
| core_reset | 52 | FP execute/commit, every MMU SEND/WAIT level, atomic send/wait/commit, and load send/wait × one/four reset cycles × first/repeated canceled epoch. Restart completes against a freshly reset architectural oracle. |
| cache_reset | 16 | Dirty writeback request/wait and refill request/wait × one/four reset cycles × ordinary/0xffff request ID. Joint reset cancels endpoint ownership and a new read observes the declared backing-memory policy. |
| resource | 1 | Identical 64 loads, addresses, byte data and fixed seven-cycle endpoint delay in simultaneously instantiated cached and uncached configurations. Only CACHE_BASE differs. Both streams must pass the same byte oracle and capacity checks; traffic and cycles are measured. |

The core matrix is executed with seed 1 / maximum delay 0 and seed 42 /
maximum delay 17. The unit matrices have explicit internal phase and delay
sweeps. Coverage comes only from post-check positive-run lines. Expected
failures never contribute cells.

## Reachability and supported-interface boundaries

CPU05 is the documented serialized engine. Divide and FP arithmetic are
combinational, so their live phases are execute and commit, not a fabricated
multi-cycle busy port. Integer DIV has no synchronous arithmetic exception;
its fault-coincident bin is excluded. FP disabled-state faults, physical
atomic/load errors and PTW faults exercise the reachable fault coincidences.

There is one unified accepted transaction and one walker. There is no second
I/D walk winner, no L1 data cache, no store buffer that can remain occupied at
FENCE retirement, and no concurrent software instruction that changes a PTE
while this same core waits for an older fetch. Executable assertions reject
an overlapping software store/pending fetch and any FENCE retirement with an
accepted core or external transaction still owned. MMU tests additionally
check ready-low saturation and real stale-response cancellation at the
production MMU interface. Cache/PTW conflicts are produced by completed
clean/dirty lines and real eviction, rather than inventing another requester.
The strongest supported SC order is checked at the authoritative cache
completion boundary; a later dirty writeback is not treated as the logical
store completion.

All SFENCE operand scopes conservatively invalidate both local TLBs in this
implementation. The encoded core tests and the lower-level fence-phase tests
jointly bind that behavior. A result already held in DONE can complete before
the fence; the next lookup must use the new mapping. No narrower invalidation
or surviving warm-reset domain is claimed. Binary64 has no narrower register
boxing requirement. Aligned two-byte compressed instructions cannot cross a
page. Base-page PPN low bits are legal physical page selection; only larger
leaves have malformed superpage alignment. Error-on-cache-hit and
writeback-error-with-clean/invalid-victim combinations have no downstream
transaction to fail and are excluded explicitly in the enumerator.

## Independent oracles and negative controls

The existing independent SV architectural model owns instruction decode,
registers, CSRs, byte memory, PMP/Sv39 translation and retirement comparison.
It never calls RTL execution/translation/CSR helpers. New rounding expectations
are analytic constants, with a separately checked core CSR integration matrix.
The independent Python relation checker reconstructs ordered memory-event
graphs from the raw core observations. The L2 fixture keeps its own byte map,
reservation model and operation reference. Source-bound original word-sign,
TLB-permission, FP-rounding and actual XOR-to-OR RTL mutation/repair archives
are revalidated unchanged. New exact controls corrupt a rounding result, MMU
result, L2 read, core retirement observation, or ordering timestamp and must
fail only at the named checker signature.

The canonical manifest regression retains every declared fast, architecture,
FP, L2, SoC and real UVM run, including every declared negative. Its archived
raw logs, build/input manifests, commands, binary/source fingerprints and
positive coverage databases are portable and are rechecked without requiring
build products or installed RTL tools. Existing archival results are preserved;
this directory contains new evidence, not rewritten historical conclusions.

## Commands

```sh
python3 tools/cpu05-backlog4.py run --jobs 1
python3 tools/cpu05-backlog4.py check
python3 tools/cpu05-backlog4.py self-test
python3 tools/cpu05-backlog4-regression.py run --jobs 1
python3 tools/cpu05-backlog4-regression.py check
```

`run` requires the pinned Verilator toolchain; archive `check` and `self-test`
use Python only. Every archived command and source digest is retained. A
matching prior binary may be reused; changed RTL, bench or oracle sources
invalidate its receipt. The evidence records the original published base
revision and source hashes, not an assertion that an uncommitted snapshot was
already published.
