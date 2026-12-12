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

## Transport identity and reset

The [transport checks](verification/transport/results.json) elaborate the
guard directly from the standalone RTL list. Both the assertion-enabled
and hardware builds ran 262,164 checks each. Of 65,536 distinct physical
tags, 65,533 returned on the acceptance edge. The final three returned out
of order. A duplicate was discarded before a provider-certified recycle.
Tag zero could then serve a different, stalled local owner. Warm reset
finished only after its response was consumed.

A second test changes only the 64-bit warm-reset counter's starting value
to 2⁶⁴ − 2. It checks the last legal reset, a delayed owner, a duplicate,
saturation without acknowledgement, and reopening on a cold reset.
Removing the acknowledgement hold and allowing warm-counter wrap each
triggered the intended checker. These cases assume the provider acknowledges
only a requested barrier and guarantees that old replies cannot recur
after reuse. The provider itself remains outside this proof.

## Four-way workload results

The [ablation campaign](verification/ablation/results.json) uses four
programs, four feature settings, two widths and seeds 1 and 42. All
64 cases passed. The independent ISA model checked 8,832 retirements.
The three enabled variants also matched 6,624 complete retirement records
against the baseline. The [raw traces](verification/ablation/traces.zip)
were byte-identical across widths and seeds. The comparison includes the
complete retirement payload and excludes timing.

Each table entry is a mean cycle count across the four width and seed pairs.
For this experiment both widths took the same cycles for a given seed.
All variants use the same program and memory image for each workload, with
a deliberate additional 600-cycle delay for each physical root read.

| Workload | Both off | Prediction only | Runahead only | Both on |
|---|---:|---:|---:|---:|
| Dependent pointer | 5,612 | 6,448 | 6,065.5 | 6,707.5 |
| Independent misses | 8,297.5 | 9,032.5 | 7,994.5 | 8,709.5 |
| Streaming | 8,383 | 9,113 | 7,982 | 8,697.5 |
| Integer compute | 2,820 | 2,820 | 2,820 | 2,820 |

Runahead alone reduced cycles by 3.65% on independent misses and 4.78% on
streaming. It increased cycles by 8.08% on the dependent pointer chain.
Prediction alone cost cycles on all three memory workloads even though
248 of 280 predictions were correct across the campaign. There were 32
replays for 32 mismatches, 120 checkpoint restores for 120 entries and
380 useful, zero late and 80 unused fills. These synthetic runs give no
basis for enabling both features by default.

In a separate four-wide binary, replacing the actual load data with the
predicted data at the tracker validation port let the baseline finish.
The prediction-only case then failed the expected
`CPU15_EVAL_VALUE_REPLAY` check at cycle 5,500. Four additional archive
tests reject a modified trace, a correlated edit to all four variants,
a missing workload and an unrelated failure. The campaign covers the
default parameter point and the indicated part of CPU15-V012. Other
mechanism parameters and the full-stage scenario inventory remain open.

## Two-hart timer delivery

The [eight boot profiles](verification/harts/results.json) instantiate two
local CPU15 cores and their coherent fabric. Both harts read their own
hart ID, program separate timer compares, retire exactly one machine
timer interrupt each, clear the interrupt and write distinct signatures.
Both widths finish in 1,651 cycles for centralized and banked delivery
and 1,646 cycles for clustered and steered delivery.

The [ROM bytes](verification/harts/timer.hex) come from the existing
[timer assembly](verification/linux/platform/boot_timer_harts.S) assembled
with LLVM 19 for RV64IMA with Zicsr and Zifencei, without relaxation or
compressed instructions. The 132-byte text section has no relocations.
Each line stores four bytes in increasing address order. The
[runner](verification/harts/run.py) substitutes one instruction to change
the expected cause or the success signature. All 16 bad images were
rejected by the signature checker.

This inherited firmware check disables value prediction and runahead.
Supervisor interrupt routing, simultaneous speculation, Linux and
userspace still require separate runs on this core.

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
  demand and exploration. Extend the default workload comparison
  to the remaining parameter points and checker controls.
