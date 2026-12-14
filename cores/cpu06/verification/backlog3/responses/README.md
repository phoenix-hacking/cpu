# CPU6 response-channel ownership supplement

CPU06-V005's original open text requires late/duplicate checks on every
implemented response channel. Publication review found that the third batch's
four negative agents reached only the external-memory-to-L2 boundary. This
supplement checks the remaining boundaries without changing production RTL or
counting another requirement closure.

## Channel map and independently observed ownership

| Channel | Physical response boundary | Independent monitor |
|---|---|---|
| 0 | Fabric to hart 0 | Accepted request ID, one outstanding owner, exact returned bytes/type |
| 1 | Fabric to hart 1 | Accepted request ID, one outstanding owner, exact returned bytes/type |
| 2 | Fabric to DMA | Accepted request ID, one outstanding owner, exact returned bytes/type |
| 3 | Shared L2 to fabric | Accepted L2 request ID, one outstanding owner, exact returned bytes/type |
| 4 | Hart 0 private L1 to fabric | Accepted command, retained pre-command entry, hit decision and response ownership |
| 5 | Hart 1 private L1 to fabric | Accepted command, retained pre-command entry, hit decision and response ownership |

The bench instantiates the unchanged production fabric, both private caches and
the shared L2. An independent memory agent supplies a deterministic address-based
value. Each request is recorded on its actual ready/valid acceptance; its response
is checked on actual completion. Private-cache reference entries change only
when the corresponding accepted command acknowledges. The monitor derives hit
and entry expectations from its own command ledger, not the DUT's cache outputs.

Each positive schedule issues 24 reads: three upstream masters, two request-gap
and response-hold settings, and IDs `fffe`, `ffff`, `0000`, `0001`. The second gap
setting reuses completed IDs with different addresses. Both harts exercise
cacheable traffic while DMA uses its supported uncached aperture. All owners
must finish with exact data, with no outstanding or duplicate completion. The
per-run accepted/completed counts are 8 for each upstream master, 36 at L2 and
24 at each L1. Two memory timing configurations, seed/delay 1/0 and 42/7, supply
48 checked program cells.

## Deliberate failures and what they establish

For each of the six channels, two **passive checker controls** retain a response
that actually completed, then replay that observation to the same ownership
checker. The duplicate arrives after its owner has completed. The late reply
arrives while a different request or private-cache command owns the channel.
The old observation replaces the current observation only at the passive
checker input; the expected owner and data are unchanged. The required failure
is the precise no-owner, request-ID or private-entry assertion for that channel.
These controls establish checker sensitivity. They do not claim that malformed
upstream or private-cache traffic was accepted by, or rejected within, the DUT.

Two additional **production assertion controls** drive the actual internal
L2-to-fabric response wire in this testbench. One substitutes a retained response
whose ID belongs to the preceding owner; the other asserts an impossible
SC-success type. Both must fail at the unchanged fabric's
`CPU06_L2_RESPONSE_ID_OR_TYPE` assertion. They exercise the actual DUT response
boundary. The force is confined to negative testbench execution.

All 14 controls run under both timing configurations, producing 28 exact
rejections. Negative runs contribute zero functional cells, including any legal
operations that completed before injection. The existing four
external-memory-to-L2 response controls remain in the original third-batch
archive and are revalidated rather than represented as newly executed runs.

L1 responses have no transaction ID or generation field. The legal protocol
permits one accepted command and its one response; the monitor checks that
ownership and the command's expected entry. An arbitrary late response identical
to the current response, or an identical recycled ID after unbounded latency,
cannot be distinguished by these interfaces. Such traffic is outside the
documented interface assumptions. Neither passive replay controls nor legal
completed-ID reuse provide an arbitrary stale-message or unbounded liveness
guarantee.

## Reproduction and retained evidence

```sh
python3 tools/cpu06-backlog3-responses.py run --verilator /path/to/verilator --jobs 2
python3 tools/cpu06-backlog3-responses.py check
python3 tools/cpu06-backlog3-responses.py self-test
```

The portable checker binds the original production sources, testbench, runner,
exact compiler/link/run commands, successful build exits, executable identity,
raw outputs and requirement evidence mapping. It requires no simulator or
original build directory. Fresh execution uses the stated simulator and C++20
toolchain. The original V005 identifier, title and mandatory interaction wording
remain unchanged.
