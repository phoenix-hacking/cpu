# CPU1 original graduation/adversarial closure

CPU01-G007 is the remaining original CPU1 gate. This qualification keeps its
title and full closure section unchanged and requires all twelve original V
scenarios and every earlier gate to validate against current source-bound
evidence. It does not replace any earlier simulation, checker, proof or receipt.

The retained full-core arithmetic/branch/handshake campaign checks the complete
supported RV32I operation classes against independent retirement and GPR models.
The mandatory interaction archives cover byte overlap, unsupported encodings,
fault priority and reset at meaningful controller/transaction boundaries. The
contract is joint endpoint cancellation on reset; persistent external responses
are not silently treated as canceled by a core-only reset.

The existing actual-source temporal-induction archive proves request ownership,
`x0`, legal controller transitions, at-most-once retirement, and conditional
progress under four-opportunity request/response fairness. Its 32 separately
solved reset-reachable witnesses prevent a vacuous proof. Three isolated RTL
mutations produce formal counterexamples. Corrupted load/result and duplicated
retirement checkers fail in the archived original regression, and the restored
source passes. The unchanged root historical replay validates these records.

`qualification.json` is reconstructed from the original V/G rows, their
interaction evidence, and the existing proof reducer. Its prerequisite counts
are counts of already measured cells, not new simulations. Physical design and
timing signoff remain outside this RTL verification task.

```sh
python3 tools/cpu01-04-backlog5.py check --cpu 1
python3 tools/cpu01-04-backlog5.py self-test --cpu 1
```

These checks require only Python and the committed source/evidence files.
