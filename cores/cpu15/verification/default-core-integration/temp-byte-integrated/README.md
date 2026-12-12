# CPU15 full-core temporary byte history

A real CPU15 long-latency root load enters runahead. The architectural
branch skips all temporary-memory operations. While the root result is
poisoned, exploration follows the fall-through and executes byte,
halfword, word and doubleword stores at directed offsets.

The independent byte-history model checks a fully forwarded overlapping
load, a mixed known/poisoned read after a poisoned byte overwrites a known
byte, and a miss after another temporary word evicts the first. The test
checks the actual per-byte forward/poison/miss masks and confirms no
physical exploratory store. Coherent memory and the entire
retirement trace agree across all mechanism configurations.

This is one directed integrated byte-history workload, not a Cartesian
product of all legal sizes, offsets, poison positions and eviction orders.
No production RTL for the healthy campaign is modified.

Replay with the exact candidate 6468285166334f80b05d4eead917baf05ac46f52,
Verilator 5.054 and GCC 14.2. The sibling generator only supplies source
text and does not rerun prior campaigns.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    python3 verify.py .

A separate six-wide RTL control deliberately fails to mark a poisoned
overwrite as poisoned. The same checker must reject it in the runahead
case. The reproducer builds the mutant in a separate output directory.
