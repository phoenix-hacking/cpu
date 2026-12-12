# CPU15 warm reset while a timer and an older runahead response are pending

This is a single reachable DRAIN cross on the CPU15 policy release candidate.
The underlying recovery fixture's independent ISA, checkpoint, coherent
memory, full-owner and stale-reply checkers remain in place. The new program
enables machine timer interrupt delivery through retired CSR instructions.
A warm request begins while the coherent provider holds the real trigger and
an accepted exploratory read. The test raises the external timer level before
releasing the trigger and observes a genuinely eligible IRQ on the physical
response edge. The exploratory read still has to drain; its canceled result
cannot fill the cache.

The checker requires that there is no visible trap/retirement during drain,
that the saved architectural image restores before local reset, that local
reset clears the trap CSRs and interrupt enables, and that reset is acknowledged
only after accepted owners drain. The test drops the external timer interrupt
after acknowledgment, models the reset architectural state independently and
requires a checked restart. It injects the genuine old trigger response after
restart while a new owner is live and requires exactly one stale rejection
without disturbing that owner. Committed memory survives; exploratory stores
remain invisible.

This witness does not check a timer held across software re-enabling interrupts
after reset, the other runahead states, simultaneous branch/value/trap
arbitration, board-level timer generation, or full CPU15 graduation.

To reproduce, use a checkout of exact candidate
`6468285166334f80b05d4eead917baf05ac46f52` and pinned Verilator 5.054 and
GCC 14.2. Use a fresh output directory. The receipt records actual pinned
inputs and executions; the original reset campaign does not need rerunning.

```sh
bash reproduce.sh /path/to/exact-candidate /path/to/output
```
