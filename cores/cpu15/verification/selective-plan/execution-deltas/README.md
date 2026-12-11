# CPU15 selective reissue: width and fallback deltas

Using the same source hashes and fixture as the [six-wide experiment](../live-execute/README.md), two new runs elaborated with `-GWIDTH=4` passed 272 reference retirement checks. Each checked a corrected load, operand recapture and reissue of its two dependents, preservation of independent work, and the final store. The six-wide binaries and logs were not rerun.

This remains a separate opt-in core with a settled centralized integer window. It does not qualify the default RTL, other window types, interrupt/reset overlap, or Linux.

```sh
bash cores/cpu15/verification/selective-plan/execution-deltas/reproduce-delta.sh width-four /tmp/cpu15-selective-four
```
The separate six-wide fallback fixture enables ordinary result prediction, outside the allowed selective profile. On both seeds the candidate mask was present, but the core immediately chose the original inclusive recovery: no hold and no selective reissue. The old load token was killed, a fresh corrected load token retired, and 272 independent retirement checks and the checked stores passed. This verifies one unsupported profile only, not arbitrary recovery combinations.

```sh
bash cores/cpu15/verification/selective-plan/execution-deltas/reproduce-delta.sh fallback-predictive /tmp/cpu15-selective-fallback
```
