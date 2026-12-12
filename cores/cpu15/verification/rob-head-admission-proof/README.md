# CPU15 ROB-head admission cone

These conditional solver checks bind the exact RTL that selects the actual
ROB head and compares the incoming load token with that head. Subject to
the visible ROB prefix being age-ordered with nonwrapping tokens, an
admitted load cannot have an older unresolved store or fence still in
the ROB. These queries are unsatisfiable at 16 and 32 entries. A valid
head-load admission and a variant with the load-owner token comparison
removed both have satisfiable controls.

The other admission gates are modeled conservatively. The proof assumes
rather than derives the sequential ROB prefix invariant. It does not
exclude older **retired** stores that are still in memory service, or
qualify every reachable recovery event. CPU15-V003 remains open.

The source-bound receipts cover original production RTL at
`315809c49b39b67465686883200bb309643dd09d` and the candidate RTL at
`6468285166334f80b05d4eead917baf05ac46f52`. From the intended checkout:

```sh
python3 cores/cpu15/verification/rob-head-admission-proof/check.py \
  --backend cores/cpu15/rtl/policy_integrated/cpu15_policy_backend.sv \
  --control cores/cpu15/rtl/policy_integrated/cpu15_policy_prediction_control.sv \
  --solver z3 --out /tmp/cpu15-rob-head-proof
```
