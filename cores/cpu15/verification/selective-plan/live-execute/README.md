# CPU15 selective reissue: opt-in six-wide execution experiment

This fixture derives four separately named modules from the actual CPU15 policy core, backend, prediction tracker integration, and operand fabric. It does not change CPU15's default RTL or the Linux boot target. Use it to study localized repair of an integer dependency chain after one wrong load-value prediction.

The experiment requires a centralized, settled window with no fusion, ordinary result prediction, competing recovery, warm-reset drainage, runahead, or interrupt. The load's actual value and positive LSQ order evidence must agree with its live head owner. The hold for the actual head writeback is bounded to four cycles. If the eligibility checks fail or the hold expires, the original inclusive recovery path remains available.

On a selective repair edge the head and independent completed instructions retain their owners. Younger affected operations have their issue, completion, and route/operand state cleared. This forces normal recapture of the corrected load value and the subsequent corrected intermediate result. Merely re-arming the issue state with the same tokens retains the stale operands; the independent retirement oracle caught that in the failed development control.

The positive fixture checks accepted execution operands, exactly two issues per affected instruction and one per observed independent instruction, retirement with all five original owners, reference instruction/state comparison, and the independently checked final store. This fixture does not establish correctness for arbitrary mixed windows, other widths or delivery modes, or interrupt/reset overlap.

Use an empty output directory:

```sh
bash cores/cpu15/verification/selective-plan/live-execute/reproduce-execute.sh /tmp/cpu15-live-execute
python3 cores/cpu15/verification/selective-plan/live-execute/verify-execute.py cores/cpu15/verification/selective-plan/live-execute
```
