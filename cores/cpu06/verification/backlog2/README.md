# CPU6 stable states, independently delayed dirty transfer and atomics

This archive closes CPU06-V001, V002 and V006 for the supported serialized MSI
controller. The root integration reviewer checked the applicability arguments
against `cpu06_l1.sv` and the `PEER_WAIT`, transfer and `PEER_CHANGE_WAIT` states
of `cpu06_fabric.sv` on December 13, 2026. The requirement text is unchanged.
No production RTL defect or change is claimed.

| Product, per timing | Axes | Cells |
|---|---|---:|
| Stable transitions | Both initiators × six reachable stable pairs × READ/WRITE/LR/SC/AMO × three held-response lengths | 180 |
| Dirty value and acknowledgment ordering | Both dirty owners, owner/peer requester, neither/data-only/change-ack-only/both holds, three nonzero hold durations when a hold exists | 22 |
| Competing atomics | Both reservation owners × W-low/W-high/D × peer LR/all nine AMOs/successful peer SC × same bytes/same granule/adjacent granule × three post-LR ownership states | 594 |

The entire 796-cell product runs at `(seed, maximum delay)` settings `(1,0)`,
`(42,7)` and `(257,31)`: 2,388 observed cells. A cell is emitted only after the
independent byte ledger, accepted-owner and response-ID monitor, permission
checker and its explicit per-cell expectations pass.

The reachable two-cache stable pairs are I/I, S/I, I/S, S/S, M/I and I/M.
Initialization uses ordinary requests, and the actual exposed cache state is
checked before each request. Invalid SC attempts preserve the contract, writes
acquire exclusive dirty ownership, and reads/LR retain a permitted copy.
Both the chosen response holding and real memory service delays are exercised.

## Dirty data and change acknowledgment are separate phases

One `l1_rsp_t` atomically contains the peek result and cache data, and its fields
remain stable while its valid response is held. The full dirty-intervention
operation has more than that response. `PEER_WAIT` first consumes dirty data;
the fabric then completes two transfer responses; only afterward can
`PEER_CHANGE_WAIT` consume the ownership-change acknowledgment. Reverse ordering
is unreachable in this FSM, but delaying the data response and delaying the
change acknowledgment are independently reachable and independently tested.

For each owner-to-peer direction the bench executes neither phase delayed,
only data delayed, only change acknowledgment delayed, and both delayed. A
passive order ledger requires the newest complete line at data acceptance,
exactly two intervening completed transfer responses, and one subsequent change
acknowledgment. It rejects an early or duplicate acknowledgment. The backing
memory is explicitly checked to differ from the dirty owner's newest value
before the request. Same-owner reads are separately checked M hits, and do not
pretend to execute peer-transfer phases. The three memory timing configurations
apply to the whole product. These tests close all reachable ordering cells,
not an imagined independent-data/channel implementation.

Atomic tests distinguish an LR owner in M, owner-only S, and shared S/S. Every
interfering atomic is a real completed request. Peer SC first obtains its own
LR and is required to succeed. Each original owner's SC must then have the
outcome implied by granule overlap and operation; a separate unrelated request
also completes in the interval. After interference ends, a new LR/SC must
succeed under the fixture's finite fair service. No general LR/SC liveness or
RVWMO theorem is inferred from those bounded trials.

The required negative corrupts one observed dirty response and must fail only
at `CPU06_CHECK CPU06_DIRTY_VALUE authoritative data`. It is explicitly an
observer control. Its partial execution never contributes positive cells.

```sh
python3 tools/cpu04-07-backlog2.py run --cpu 6 --jobs 2
python3 tools/cpu04-07-backlog2.py check --cpu 6
```

Raw logs, exact compiler/run commands, pre-build input receipts, full source
fingerprints and executable identities are retained. Archive checks need only
Python and committed files. The other 16 CPU6 requirement rows, overlapping
transactions, independent-channel protocols and formal graduation remain open.
