# CPU15 timer interrupt and physical trigger response on the same edge

This campaign targets the actual CPU15 policy core. It builds on the
ordinary trigger-return oracle without changing that fixture or previously
accepted evidence. The program initializes machine timer interrupt enable,
global interrupt enable and the machine trap vector; the fixture applies the
timer interrupt at the **core input** on the edge of a genuine accepted
trigger response from the coherent provider. It does not claim a
board-level interrupt-controller or timer-device test.

The independent model checks program and trap retirement, committed
registers and memory, and precise restart after MRET. While the runahead
barrier is live, ordinary retirement, allocation and visible stores are
prohibited. The run is accepted only if the interrupt is taken at the
restarted trigger PC after architectural restoration, with the correct
machine timer cause and handler PC. The IRQ stays asserted until the
architectural event has been observed and must be accepted exactly once.

| Response edge | Expected registered notification |
|---|---|
| ENTRY | One cycle later, in ENTRY |
| EXPLORE | One cycle later, in DRAIN; IRQ pending cancels EXPLORE |
| DRAIN | One cycle later, in DRAIN |
| RESTORE | Suppressed after the epoch restores |

Run from the repository root with Verilator 5.054 and native GCC 14.2:

```sh
m=cores/cpu15/verification/policy-trigger-irq
bash "$m/run.sh" /path/to/output
python3 "$m/validate.py" "$m/recorded"
```

This bounded scenario expands the combined V004, V008 and V011 evidence.
It does not claim every age-priority combination, architectural trap or
warm-reset coincidence, full graduation, or CPU15 Linux boot.
