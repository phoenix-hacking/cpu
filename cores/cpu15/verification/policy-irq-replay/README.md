# CPU15 timer request concurrent with branch/load recovery

Two actual six-wide policy-core cases raised a machine timer interrupt on
the same edge as an older wrong-value load replay and a genuinely eligible
younger branch mispredict. The older inclusive replay won, and the
interrupt was then taken two cycles later at the exact restarted load PC.

The actual handler executed MRET to that PC; the load acquired a distinct
fresh physical request, obtained the true coherent value, and completed
under the independent retirement and store oracle. Both seeds together
checked 80 retirements. Negative alterations to the recorded edge,
precise PC, and retry identity are rejected by the offline checker.

[Receipt](receipt.json) binds the unchanged lower-level sources, exact
executable identity, testbench, native evidence and logs. This does not
qualify another width, simultaneous architecturally taken traps, selective
dependent replay, wrap of identity fields, or CPU15 graduation.

Run new simulations only if needed:

    bash cores/cpu15/verification/policy-irq-replay/reproduce-irq-replay.sh /path/to/output

Or check existing evidence without simulation:

    python3 cores/cpu15/verification/policy-irq-replay/verify-irq-replay.py cores/cpu15/verification/policy-irq-replay
