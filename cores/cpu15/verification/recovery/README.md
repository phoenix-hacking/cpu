# CPU15 integrated recovery qualification

This additive campaign exercises actual CPU15 runahead recovery through six
state-targeted warm-reset profiles and architectural restart. Its
[test plan](testplan.md) defines the exact stimuli, independent observations and
finite boundary. Earlier wave-three source and evidence remain unchanged.

One healthy SystemVerilog binary executes all six profiles for each seed. Each
case checks an independent architectural model, all 4,096 checkpoint bits,
actual restored register storage, coherent-memory preservation and a full
344-bit transaction-owner ledger. Delayed trigger responses and canceled
prefetch responses remain genuine external obligations. After each warm reset,
a genuine old response is replayed while fresh ownership is live and must be
rejected without damaging the restart.

A companion negative binary mutates production restore behavior and must fail
the independent `CPU15_RECOVERY_RESTORE` checker. A successful compile or an
unqualified log does not establish a passing campaign. The current source-bound
certificate and archive must pass the independent validator.

From the repository root:

```sh
sh tools/bootstrap-cpu14-wave3.sh
python3 cores/cpu15/verification/recovery/run.py run --jobs 2
python3 cores/cpu15/verification/recovery/run.py validate
python3 cores/cpu15/verification/recovery/test_runner.py
```

All original CPU15-V001–V012 and CPU15-G001 stage obligations remain open. This
campaign contributes finite recovery/reset/identity evidence and does not by
itself graduate CPU15 or claim physical signoff.
