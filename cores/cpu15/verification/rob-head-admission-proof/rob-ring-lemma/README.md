# Inductive ROB ring geometry lemma

Source checks pin the single-cycle retirement, recovery, and append operations
in the original and candidate backends. In this abstract projection, removing
a retirement prefix, dropping a token-ordered recovery suffix (or flushing),
and appending new nonwrapping tokens preserves an ordered valid prefix without
overwriting a retained entry. Both widths (4 and 6) and 16/32 entries are
covered. Wrapped-head witnesses and broken-transition controls are satisfiable.
The receipts record 21 outcomes per source variant.

This is not whole-RTL transition equivalence. It projects away in-flight
completion, fused-issue metadata, memory service, and detailed data state.
The open sequential ROB binding and memory interaction checks stay visible.

```sh
python3 cores/cpu15/verification/rob-head-admission-proof/rob-ring-lemma/check.py \
 --source cores/cpu15/rtl/policy_integrated/cpu15_policy_backend.sv \
 --solver z3 --out /tmp/cpu15-rob-ring
```
