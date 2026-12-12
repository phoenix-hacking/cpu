# CPU15 RESTORE-state warm reset with an eligible timer and a retained trigger

This is deliberately separate from the earlier DRAIN overlap. The real
exploratory prefetch has drained before checkpoint restoration; the ordinary
trigger is still physically outstanding. The test presents warm reset and
machine timer together on the RESTORE edge. It independently checks the
restored register image, no leaked retirement or temporary store, the
original trigger draining afterward, and local reset following complete
ownership drainage. The stale duplicate after restart is the real saved
original response, and must be discarded without disturbing the fresh owner.

The external timer remains asserted across the reset acknowledgment and
software rearm. The core must take the timer exactly once at the resumed
architectural boundary and MRET to the correct PC. The checker tests the
actual candidate; no production sources or provider behavior are modified.

This is one finite RESTORE/scheduled-drain case, not full reset scenario
closure. It covers no live exploration at restore but still has a live
ordinary trigger; a no-outstanding-memory variant is separate.

Use exact CPU15 candidate 6468285166334f80b05d4eead917baf05ac46f52 and the
pinned Verilator 5.054 and GCC 14.2. The sibling generators are used for
source text only.

    bash reproduce.sh /path/to/exact-candidate /path/to/fresh-output
    python3 verify.py .
