# Same-edge order revocation with an equal load value

Given a real LSQ negative verdict on the live prediction owner's token,
the existing CPU15 predicates block retirement even if the value matched
and ordering was previously accepted. Active speculation also blocks
fresh store admission. The exact omitted-current-negative control has a
counterexample allowing retirement, while a different owner's verdict
and a legal matching verdict have positive controls. Five checks pass on
each exact source variant.

This combinational proof assumes the LSQ has produced the stated negative
with the correct token. It does not establish cause coverage, provider
ordering, or withdrawal of a store request already held at an interface.

```sh
python3 cores/cpu15/verification/rob-head-admission-proof/order-revocation-lemma/check.py \
 --control cores/cpu15/rtl/policy_integrated/cpu15_policy_prediction_control.sv \
 --backend cores/cpu15/rtl/policy_integrated/cpu15_policy_backend.sv \
 --lsq cores/cpu15/rtl/integrated/cpu15_lsq.sv \
 --core cores/cpu15/rtl/policy_integrated/cpu15_policy_core.sv \
 --solver z3 --out /tmp/cpu15-order-revocation
```
