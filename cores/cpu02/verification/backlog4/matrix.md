# CPU02 redirect, stall and reset interaction closure

This supplement preserves the original V007 and V012 wording. It instantiates
the production core and uses the existing independent RV32I interpreter, byte
memory and architectural data-request permission list. No internal state is
forced. Four instruction/data request/response gates receive independent seeded
patterns; every eighth cycle releases the gates. These bounded endpoint
schedules are simulation conditions, not an unbounded progress proof.

## Complete finite V007 domain: 76 reachable cells

`mask` is the exact five-bit `{WB,MEM,EX,ID,IF}` valid vector. `stall` is the
exact four-bit `{load_use,MEM,EX,ID}` stall vector. The inventory is generated
before simulation from the following control relationships and then requires an
actual positive count in each cell:

* With no redirect, zero stall is possible for all 32 valid masks.
* A redirect requires valid EX and successful EX advancement; MEM is ready and
  all four stalls are zero. This gives 16 redirect cells.
* A nonfaulting wait requires valid MEM. MEM stalls; occupied EX also stalls;
  occupied ID stalls precisely when occupied EX cannot advance. There are 16
  cells. Load-use may additionally assert for the eight masks with EX and MEM.
* On a data-error response, the fault cancels EX/ID/load-use stalls immediately,
  while MEM has not yet registered completion. Four cells have MEM+EX and any
  IF/ID, with only MEM stall. WB is empty because the accepted data request was
  earlier and MEM cannot refill WB before the response is registered.

The remaining 948 of the nominal 2×32×16 product are excluded by those source
relationships. `mem_complete`, `mem_fire`, `ex_fire`, `redirect_now`,
`trap_pending`, and the debug stall assignments in `cpu02_core.sv` establish the
relationships. WB drains on every cycle and data response acceptance requires a
previously accepted request (`mem_q.sent`). On a MEM/WB fault, younger stages
are killed; halted state contains no live stages. The existing stall-identity
assertions run throughout. Additional assertions reject a stalled redirect, a
data owner without MEM, pending data with WB, and redirect with live data.

The campaign runs 96 ordinary seeds and 16 data-fault seeds, each with seven
independent endpoint profiles. Every architectural retirement is interpreted,
all data requests are checked against an independently planned sequence, and
completed images are checked byte by byte.

## Complete finite V012 domain: 216 reachable cells

The cross is redirect × exact occupied-stage mask × instruction acceptance state
× data acceptance state. Each channel has three mutually exclusive states:

| State | Pre-reset observation and expected reset behavior |
|---|---|
| 0 | No owned pending request and no offered acceptance; includes a request held with ready low. |
| 1 | Valid and ready are asserted for the upcoming edge; reset suppresses this prospective acceptance. Instruction credit turnover is also classified here. |
| 2 | A request was accepted earlier and remains pending, with no prospective replacement acceptance. Reset cancels both the core and memory endpoint ownership. |

A data acceptance/pending state requires MEM valid. Pending data requires WB
empty. A redirect requires EX valid and no live data ownership. All other
combinations are required: 96 without data ownership, 48 at prospective data
acceptance, 24 with accepted pending data, and 48 with redirect. WB's bit in the
mask explicitly crosses reset with writeback, including redirect+writeback.

The discovery campaign records the exact seed/profile/cycle for each cell. A
separate replay reaches each actual state again, checks its four values, and
asserts asynchronous reset before the contested rising edge. Already retired
work is compared before reset. Both endpoints reset, as required by this bench's
canceling-reset contract. All memory bytes must remain unchanged during reset;
requests, retirement, valid bits, credits and retired count must clear. A new
program reads all 31 writable registers before dirtying them, then executes a
store/load and terminal trap against the independent interpreter. A stale
retirement or stale response cannot be credited to the new epoch.

Reset duration is two cycles in this complete occupancy product. Existing reset
archives retain their additional duration and dirty-register scenarios. This
supplement does not claim a response-draining reset interface, which this CPU's
declared endpoint contract does not implement.

## Checker controls and review

Corrupting a returned architectural value must cause exactly the original
`Architectural retirement mismatch` failure. Corrupting the post-reset oracle
image must fail through that same architectural comparison. An unmodified
replay repairs both controls. Archive tests separately delete, duplicate, alter
and reorder observations, change witness provenance, remove a comparison, alter
commands and forge report counts; the publication checker rejects them.

The reachability exclusions were reviewed against the original RTL by the
publication integrator. They exclude only contradictory ownership/control
states and retain every original requirement ID, title and interaction. Reduced
formal and stage graduation obligations remain independently open.
