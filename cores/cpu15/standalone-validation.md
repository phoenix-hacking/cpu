# CPU15 standalone qualification

The standalone source lists implement the integrated second milestone and
exercise part of the third. Use the [build guide](standalone.md) to replay.
The [machine-readable record](verification/standalone-results.json) keeps
source digests, simulation summaries, native covergroup counts and solver
results. Rechecking that record verifies its inventory and digests. A fresh
simulation requires the regression target.

| Profile | Behavior checked | Scope of one run |
|---|---|---|
| fast | Reissue the dependent pair and retain independent results | 136 architectural records, three stores |
| fallback | Older replay wins over a younger branch with a timer interrupt, followed by precise return and retry | 40 architectural records, three stores |
| active | Correct and wrong predictions across three epochs per case | 169 records, four warm resets and six genuine stale responses |
| uvm | Privileged prediction policy, ISA retirement, stores and committed training | Ten programs and 382 checked records |
| runahead-uvm | Warm drain, checkpoint restoration, poison, temporary stores and physical response ownership | Six profiles, 330 records and six warm resets |

The tests use Verilator 5.054, Accellera UVM 2020.3.2 and seeds 1 and 42.
Counts are per run. The two single-scenario replay tests hit 10 and 11 of
the 26 active-reset bins, respectively. The dedicated active-reset profile
hits all 26. Its goal includes six producer-bound branch events and three
replays per run. The policy fixture and its UVM subscriber have 50 ordinary
bins together. The runahead profile has 34. Illegal bins must stay at zero.
These overlapping executions measure separate properties.

## Formal scope

The [ROB check](verification/standalone/rob.py) follows an arbitrary slot
through retirement, suffix recovery and prefix allocation at 16 and 32
entries, each with four and six lanes. Nine unsatisfiable checks and four
positive or negative witnesses per geometry exercise physical prefix,
tail position, retained and new ages, and monotone token order. The model
assumes an admitted retirement prefix, capacity-respecting allocation and
no 64-bit token exhaustion. It overapproximates recovery by permitting
any surviving prefix. It does not establish each concrete redirect's
architectural correctness.

The [store check](verification/standalone/store_guard.py) gives nine
unsatisfiable queries and four witnesses. The preexisting blocked store
counterexample is excluded by the new entry condition. Responses are assumed
to match controller ownership and reset is shared. Both scripts check RTL
source expressions and prove reduced transition models. They do not prove
equivalence to the complete elaborated cores.

## Open graduation work

The full [requirement ledger](verification/current/remaining.json) applies
to the earlier named source selections. These new results narrow the ROB
prefix and held-store obligations. The full product is still open.

- Requalify inherited software, coherence, interrupts and VM against the
  standalone selection. The earlier two-hart Linux Sv39 checkpoint used a
  different binary and supplies no standalone userspace result.
- Extend ordering, prediction ownership and domain-switch coverage across
  coincident recovery events, reset and exhaustion. Complete the dependent
  replay and byte-overlap matrices under memory pressure.
- Compose the bounded service assumptions across translation, fetch,
  demand and exploration. Reproduce the four workload variants, negative
  controls and utility measurements on this exact source selection.
