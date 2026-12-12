# CPU3 — Cached RV32IMC

**Independent build** · `make local-lint` · `make local-hardware` · `make local-fast` · `make local-uvm`

[Build and verification notes](../../docs/standalone.md) distinguish the current source checks from the earlier qualification records.

**Status: RTL and executable verification implemented; full graduation and verification closure are not claimed.** **Prerequisite:** [CPU2](../cpu02/README.md). **Next:** [CPU4](../cpu04/README.md). Use the [source provenance](../../docs/sources.md) and [common assessment gates](../../docs/assessment.md); the assignments here add to all previous correctness obligations.


## Work in this CPU folder

The [implementation contract](verification/contract.md) defines the supported machine; the [executed-scenario map](verification/tests.md) connects tests to the lesson; the [validation record](validation.md) separates measured results from remaining work.

| Folder | What to inspect |
|---|---|
| `rtl/` | The mechanisms introduced by this CPU |
| `tb/` | Independent SystemVerilog reference and executable tests |
| `verification/uvm/` | UVM sequences, passive monitors, scoreboards and coverage |
| `verification/` | Contract, scenario mapping and machine-readable evidence |

## The previous bottleneck

CPU2 can overlap execution but still stalls when instruction or data memory is slow. CPU3 exploits locality with small instruction and data caches. It also introduces multiply/divide and compressed instructions, making memory supply and variable execution latency part of one integrated machine.

Study the implementation as separate submilestones. First retain RV32I and add a blocking cache. Then integrate M. Finally integrate C and instruction-fetch synchronization. This keeps a failed arithmetic test from being confused with a cache refill or instruction-boundary error.

## Cache state and a worked miss

A cache line contains data, a tag and validity; a writeback data cache also records dirty state. For the implemented 1 KiB direct-mapped cache with 16-byte lines, the address has four offset bits and six index bits. The remaining bits form the tag. The default implementation has 64 direct-mapped lines per cache. Cache-disable, associativity and line-size sweeps below are further experiments; the executable baseline does not claim those configurations.

Addresses `0x100` and `0x500` have the same index in that configuration. Load `0x100`, store a new word there, then load `0x500`. The second tag lookup misses while the victim is dirty. Preserve the victim's original tag and data, write it back to its original address, then install the requested line. Reconstructing the victim address from the new request would silently corrupt memory.

In a blocking design, accept no second demand that could overwrite miss state. A writeback buffer can later decouple victim transmission, but it introduces another owner of dirty data. Draw where the newest value lives during every cycle: cache, victim buffer, refill buffer or backing memory.

## Arithmetic and instruction boundaries

An iterative divider is a good first M implementation because its state transitions are visible. Separate result correctness from latency. The [M extension](https://docs.riscv.org/reference/isa/v20250508/unpriv/m-st-ext.html) defines divide-by-zero, signed-overflow and remainder behavior; these are ordinary defined instruction results, not invented trap cases.

The [C extension](https://docs.riscv.org/reference/isa/v20250508/unpriv/c-st-ext.html) permits mixed 16-bit and 32-bit instructions. Keep original instruction length and PC even if a decompressor supplies a normalized internal operation. A 32-bit instruction starting at byte offset 14 of a 16-byte line requires bytes from two lines. A fault fetching the second half belongs to that instruction, not to a fabricated instruction at the second line's address.

Use an instruction sequence whose compressed arithmetic places a 32-bit branch across a line boundary. Walk the fetch buffer, halfword-valid bits and resulting target. Discard both partial bytes and associated identity after a redirect.

## Failure, synchronization and historical connection

Device addresses bypass ordinary caching because reads and writes can have side effects. A memory region's attributes are part of the request contract. Never let a speculative refill turn an MMIO read into a line-sized series of reads.

Stores to executable memory create a second consistency problem: data-side completion does not automatically update stale instruction representations. Specify a local [Zifencei](https://docs.riscv.org/reference/isa/v20250508/unpriv/zifencei.html) implementation that orders prior instruction-memory stores and clears or refreshes the necessary fetch/cache state. Merely clearing an I-cache valid bit is insufficient if a stale refill can reinstall the old line afterward.

The historical cache lesson is that a small fast memory works only because access patterns reuse addresses and nearby data. The project's MICROARCH reading supplies commercial experiments; label those measurements as empirical. CPU3's exact cache geometry is a curriculum design, not a replica of a historical processor.

## Incremental SystemVerilog work

1. Implement tag/data arrays, hit selection, refill and dirty eviction FSMs with one outstanding miss. Document the synchronous-memory latency expected by RTL.
2. Add an uncached path and explicit line/transaction ownership during stalls and errors.
3. Implement `muldiv` with a busy/complete handshake; preserve cancellation and precise retirement.
4. Add RVC alignment/decompression and preserve original instruction boundaries in retirement records.
5. Implement instruction synchronization and counters for hits, misses, evictions, memory bytes and execution-unit waits.

## Verification obligations

Test compulsory, conflict and capacity misses; dirty eviction with delayed acceptance; refill errors; byte stores; back-to-back same-line accesses; and reset during a miss. Assert that every dirty eviction uses the victim identity and that a failed refill never becomes a valid complete line.

Test multiplication high halves, signed/unsigned combinations, division corner cases, compressed reserved encodings, mixed instruction lengths, line/page-boundary fetches and redirects with a partial instruction buffered. Modify a stored instruction, execute synchronization, then show the new encoding retires. Maintain an independent SV memory scoreboard.

## Measurement, ablation and exit

Measure I/D MPKI, hit/miss latency, writeback traffic, code bytes fetched, and total execution time. Compare cache-disabled and cached runs; sweep sets, ways and line size separately. Compare compressed and uncompressed versions of the same computation. Do not attribute different compiler algorithms to cache policy.

Graduate only when the selected RV32IMC plus Zifencei contract, fault policy and memory attributes are explicit. Explain why a dirty victim cannot be overwritten, why larger lines can waste bandwidth, and why compressed instructions complicate fetching more than arithmetic. CPU4 turns this core into a protected machine that interacts with asynchronous devices.

The [stage verification plan](verification.md) defines stable UVM scenario IDs, independent checking, coverage crosses, and assertion/formal obligations for the complete graduation target. Planned tests require explicit execution evidence before being reported as passed.
