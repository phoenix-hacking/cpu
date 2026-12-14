# CPU6 failed-quiesce retry supplement

Publication review found that CPU06-V011's original open text explicitly
required failed-quiesce retry, while the third-batch archive retained only
successful quiescence, cold reset and warm reset. This supplement executes the
existing `cpu06_quiesce_retry_tb.sv` against the unchanged production fabric,
L1 and L2. It strengthens that same requirement and adds no closure to the count.

Both harts cross errors on the first and second beat of an L2 dirty-victim
writeback. The dirty L1 owner must survive the error, the acknowledgment remains
an error while the request stays asserted, and no spurious automatic retry is
allowed. Deasserting and reasserting quiesce retries the operation after the
endpoint error is removed. The independent memory model checks both dirty
victim halves, the original owner bytes, the live peer's reads and final memory.
Each run includes 80 acknowledgment/error-hold observations. Three deterministic
timing configurations (`seed/delay` 1/0, 42/7 and 257/31) produce 12 checked cases.

A separate retained RTL control changes the failed-quiesce error indication to
a successful completion indication. The unchanged bench must reject this exact
defect at `CPU06_QUIESCE_FALSE_COMPLETE`, before any passing case. The control
contributes no functional coverage. Production RTL is never changed.

The source snapshots, exact generation/link commands, successful build exits,
raw command/provenance headers, executable hashes and simulation logs are
retained. Portable archive checks require only Python and these files; they do
not execute the simulator or rely on its original build directory. Damaged
archive controls reject wrong identities, missing/duplicate cases, mismatched
executables, hidden errors, unrelated assertion failures and positive markers
in the negative run.

```sh
python3 tools/cpu06-backlog3-retry.py run --verilator /path/to/verilator --jobs 1
python3 tools/cpu06-backlog3-retry.py check
python3 tools/cpu06-backlog3-retry.py self-test
```

This is finite supported-protocol evidence. Abrupt reset of a dirty private
owner, unbounded external response delays, and pre-reset responses surviving a
joint cold reset remain outside the documented interface contract.
