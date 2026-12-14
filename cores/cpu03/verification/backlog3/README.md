# CPU3 instruction synchronization

This batch closes CPU03-V010 with 18 complete-core self-modifying-code cells:
three modification forms × cached/buffered/in-flight old representation × two
timing schedules. The forms are a compressed instruction halfword, the upper
halfword of a 32-bit instruction, and an entire 32-bit instruction. The old code
writes 1 to x5; synchronized new code must write 21.

The cached case first calls the old function and observes its actual I-cache
residency when the modifying store is accepted. It returns through real
instructions, stores the replacement, executes FENCE.I, and calls the new code.
The buffered case delays an older data fill while an independent EX operation
holds FENCE.I in ID; the target's old instruction is observed in the frontend
buffer before serialization flushes it. Simply placing a target after FENCE.I
would not establish that witness on this single-request fetch interface.

The in-flight case captures the old instruction bus data before maintenance.
It releases that saved response either during data maintenance or after data
writeback, when the controller waits for the old fetch to drain. The latter
case returns an old response even though backing bytes already contain new
code. FENCE.I must drain that ownership, invalidate the old I-cache contents,
and fetch the new instruction. The bus response is deliberately held, never
injected without an accepted owner.

All state changes use instructions and public bus handshakes. Hierarchical
reads observe stage identities, cache residency and maintenance phase; no DUT
state is assigned. A separate sequential RV32IMC interpreter compares every
retirement, and a distinct byte endpoint checks writeback data against the
architectural image. The 18 cells produce 414 exact retirement comparisons;
the repair replay repeats them. Each cell requires one modifying store, one
fence retirement and one execution of the changed instruction. Cached cases
also require exactly one preceding execution of the original function.

The isolated `missing_icache_invalidate.sv` negative suppresses only read-only
cache invalidation. It must fail the independent retirement check. A corrupted
new-code observation independently validates that checker. Build errors,
watchdogs, wrong failure signatures or unrelated assertions earn no credit.
The final unmodified run must restore all 18 passing cells. Production RTL is
unchanged, and a missing-invalidation mutation is not described as a newly
discovered production defect.

```sh
python3 cores/cpu03/verification/backlog3/run.py run --verilator /path/to/verilator
python3 cores/cpu03/verification/backlog3/run.py check
python3 cores/cpu03/verification/backlog3/test_archive.py
```

The portable check reconstructs the bench and isolated mutation, verifies exact
compiler inputs/options, run-to-binary bindings and raw logs, and rejects
missing or duplicated cells. These finite measurements do not establish CPU3
formal safety, full-stage graduation, ISA certification or physical signoff.
