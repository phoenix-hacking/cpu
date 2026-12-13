# CPU25 — Chiplet and tiered-memory system

**The [cumulative CPU25 system](sync/README.md) builds on CPU24.** Start with the [ordered local RTL](sync/rtl.f) and the [current requirement ledger](sync/requirements.json). Run `make report CPU=25` from the repository root to check both the original campaign and the integration evidence.

## Original development build

CPU25 runs the CPU22 RISC-V processors, directories and timed DRAM controllers across six independently replayed packet streams. The reference machine has four compute domains, 64 SMT2 tiles, 128 harts and an I/O chiplet with a separate clock. Controllers 0 and 1 form the fast tier. Controllers 2 and 3 model a slower capacity tier.

The [original validation report](validation.md) covers the three CPU22-based development waves. Its measurements and integration status refer to that earlier build.

| Start here | What to look for |
|---|---|
| [Build and replay](wave-plan.md) | Run `make report CPU=25` at the repository root or `make report` here. |
| [Hardware contract](contract.md) | Packet format, delivery ordering, crossing assumptions, recovery limits and firmware registers. |
| [Processor top](rtl/cpu25_system.sv) and [fabric](rtl/cpu25_numa.sv) | Follow a load from a local processor through the request bridge and back to retirement. All RTL inputs are local. |
| [Stage requirements](verification.md) and [results](verification/results.json) | Inspect the scenarios, measured bins, errors the checkers must detect and source fingerprints. |

## What happens when the last acknowledgement disappears?

Start with 10 in a line. Another domain submits an atomic add of 7. The receiver accepts the packet and advances its next expected number. The acknowledgement disappears. The sender still owns the replay entry, so it retransmits that packet with the same identity.

A duplicate has a valid CRC and an older number. The receiver regenerates the cumulative acknowledgement without offering the atomic operation to the directory again. The fabric monitor must see one write, the requester must receive 10, and a third domain must read 17. If the newest acknowledgement overtakes an older one, the older one cannot move the release pointer backward. Run `make package` and inspect [the atomic checker](tb/package.svh).

This example separates three events. A transport acknowledgement frees a replay entry. An installation at a directory home establishes a coherent result. Instruction retirement makes the architectural outcome visible. Only the last two can establish that the program obtained the intended result.

## What happens when the owner or its link fails?

The latest bytes can live in a remote modified copy. A failed supply path leaves an outstanding debt. Fetching the backing copy would risk returning stale data. The receiver can retry after a warm link retrain because its delivery ledger has retained power. When that guarantee is lost, the fabric reports a terminal fault and blocks use of the affected transaction. A supervisor must treat an accepted operation with a missing final acknowledgement as having an uncertain external outcome.

The [link test](tb/cpu25_link_tb.sv) injects corruption, dropped packets, ACK loss and reorderings. The [recovery test](tb/cpu25_recovery_tb.sv) polls the sideband through warm resets, failed retention and epoch exhaustion. Compare the link counters with the architectural results before deciding whether to retry an operation.

## When is moving a page worth it?

The serialization home stays fixed while the backing controller changes. A read that hits in a home can therefore cost the same after migration. In the measured 64-tile hashed case, eagerly following a changing client made all 128 reads controller-local and took 87,503 cycles. Keeping the page fixed took 2,330. Four full page copies dominated the short phases.

For a controlled experiment, compare `make pressure` with the six placement policies in [the NUMA suite](tb/scenarios.svh). Count useful data, frame overhead, duplicate traffic and time spent waiting for credits separately. A bandwidth figure derived from wire bits alone includes work the program never requested.

This digital model abstracts PHY training and link occupancy. The [UCIe specifications](https://www.uciexpress.org/specifications) are background reading. Electrical compliance, package timing, thermal limits and yield require separate evidence.
