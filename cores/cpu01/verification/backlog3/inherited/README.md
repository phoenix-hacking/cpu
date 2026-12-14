# CPU1 inherited mandatory scenario evidence

The original V004, V005, V006 and V012 requirements were already checked before
this batch. Their original source-bound summaries remain untouched in
`verification/evidence/`. The associated raw build and run artifacts were not
present in the available checkout, so this campaign reruns only those missing
proof-of-execution records. These are **zero new requirement closures**.

The production core, original independent SystemVerilog control-transfer and
byte-memory benches, and original UVM reset test are unchanged. Control transfer
exercises all 32 original jump cells and an invalid reset PC. Byte memory runs
all 260 original cells under delays 0 and 3, plus exact failed-read and
neighboring-byte checker controls. Reset runs the original 34 phase/duration
cells under seeds 1 and 42: 68 architectural epochs per seed, with all 31 writable
registers dirtied and checked after each reset. The joint core/endpoint reset
contract remains the one in `verification/contract.md`.

`python3 tools/cpu01-backlog3-inherited.py run` reproduces the campaign;
`check` revalidates it without an installed simulator, UVM library, binary or
build directory. `self-test` rejects damaged observations, receipts and results.
Fresh execution requires Z3 for the original UVM constraints; use `--solver`
to select its executable when it is not available through the pinned tool
directory or PATH. The solver identity and exact environment are recorded.
Raw logs, coverage databases, exact compiler/link/run commands, compiled-source
hashes, simulator version, UVM dependency manifest and binary hashes are retained.
The portable check authenticates archived execution records; it does not execute
the archived binary or make a new formal, exhaustive correctness or timing claim.
