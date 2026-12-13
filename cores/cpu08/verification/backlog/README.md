# CPU8 backlog: architectural-name reservation

This campaign closes **CPU08-V003** for the implemented scoreboard backend.
It checks the complete declared interaction matrix, rather than interpreting
the earlier twelve scenario groups as cross coverage.

The matrix has **3,831 distinct cells**:

- Five integer writer classes: ALU, multiply/divide, FP-to-integer, control/link, and serial
  result (including loads and CSR service). Two FP writer classes: FP and serial
  FP load. The synthetic FU boundary isolates ownership from arithmetic.
- Every writable destination: x1–x31 and f0–f31. Integer x0 does not reserve a
  scoreboard name; the test checks it stays zero in every cell.
- A free-name allocation control for each writer and destination: 219 cells.
- Every ordered same-namespace pair of writer classes, with the first writer
  either executing or completed but held from retirement, and the replacement
  accepted on the retirement edge or on a later edge: 3,612 cells.

The checker requires the second writer to stall while the first owns the name,
including its completion edge; completion does not release the reservation.
It then checks retirement, the exact new allocation, all three captured source
values, the new result, and final reservation release. No DUT state is forced.
A deliberately compiled RTL variant that ignores the WAW reservation is rejected
by the ordinary testbench before the faulty dispatch edge. The original native
unit campaigns and both prior observer-negative controls also run on the same
source snapshot.

## Evidence and reproduction

`results.json` contains source hashes, raw-log hashes, command arrays, parsed
cell identities and the exact negative outcome. `logs/` and `receipts/` are
committed; generated simulation binaries remain reproducible build products.
The isolated defective RTL is retained as text under `mutants/`, outside the
production source lists.

```sh
python3 tools/cpu08-10-backlog.py run --cpu 8 --jobs 2
python3 tools/cpu08-10-backlog.py check --cpu 8
```

The check command re-parses the complete cell list and negative diagnostics and
rejects changed source/artifact hashes. It does not rerun a simulator. This is
finite backend interaction evidence. Other CPU8 scenario crosses, the missing
arbitrary-delay stale-owner proof, formal progress, inherited full-stage
qualification, and OS gates remain open.

The recorder snapshots the complete source inventory before running and rejects
any change during the campaign. Archive checks compare canonical build and run
fingerprints, embedded source maps and runner identities, require the exact
artifact inventory, and regenerate each reviewed matrix-mutant transformation.
The targeted validator rejection controls can be rerun with:

```sh
python3 tools/cpu08-10-test-backlog.py
```
