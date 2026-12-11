# CPU15 timer and recovery: four-wide delta

Two newly elaborated four-wide runs pass the same architectural oracle:
a machine timer request arrived on the edge of older wrong-value load
replay and a younger branch mispredict. The core took the precise
interrupt two cycles later, returned to the exact producer instruction
via MRET, and issued a new physical request for the correct value. Across
both seeds the checker compared 80 retirement records.

The [receipt](receipt.json) identifies the distinct four-wide executable
and matches the original testbench and source manifest. The local checker
requires a four-wide log and rejects the six-wide archive as a substitute.
The scope is centralized inclusive recovery. This does not qualify
selective dependent replay, other interrupts, arbitrary coincident traps,
or full CPU15 graduation.

    bash cores/cpu15/verification/policy-irq-replay/width-four/reproduce-four.sh /path/to/output

The saved outcomes can be checked offline with `verify-irq-replay-four.py`.
