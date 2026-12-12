# CPU3 arithmetic interaction evidence

`cpu03_unit_tb` now requires the complete legal products named by CPU03-V001
and CPU03-V002, in addition to its independent result comparison, response
backpressure, abort, reset and reuse checks. A cell is incremented only after
the real iterative unit's response matches the separately authored
SystemVerilog ISA model.

| Requirement | Measured product | Legal cells |
| --- | --- | ---: |
| CPU03-V001 | MUL/MULH/MULHSU/MULHU × encoded operand sign pair × zero/nonzero high half | 30 |
| CPU03-V002 | DIV/DIVU/REM/REMU × zero divisor/signed overflow/ordinary × result bit31 | 16 |

The high half follows each multiply operation's signedness. For MUL, whose
low half is independent of signedness, the full-product classification uses
two signed operands. Its low half is additionally compared directly with that
extended product. `result bit31` is a bit-vector sign class; an unsigned
quotient with bit31 set is not described as a negative mathematical value.

The two unreachable multiply cells are MULHSU and MULHU with both input MSBs
set and a zero high half. The first full product is negative and nonzero; the
second is at least 2^62. Divide-by-zero quotient results are always all ones.
Only DIV and REM have signed overflow; their specified results are 0x80000000
and zero. The extractor enumerates these legal sets independently and rejects
extra, missing, duplicate or zero-count cells.

The unit still checks all 49,152 compressed patterns and its cache tests. Its
arithmetic sweep retains twelve operand values squared plus 32 random pairs
per operation, five abort/reuse checks and one reset/reuse check, giving 182
checked responses per operation and 1,456 in total. The 46 cell counts must
sum exactly to those responses. The extraction step also revalidates all four
whole-core canonical timing runs and both UVM multiply/divide seeds; isolated
unit evidence alone cannot close the two integrated requirements.

```sh
make regress CPU=3 JOBS=1
python3 cores/cpu03/verification/report-arithmetic-matrix.py --close-requirements
python3 cores/cpu03/verification/test-arithmetic-matrix.py
```

The source-bound record is `verification/evidence/arithmetic-matrix.json`.
The report does not claim closure of reset/cache/compressed interaction
requirements, formal proof, external ISA certification or stage graduation.
