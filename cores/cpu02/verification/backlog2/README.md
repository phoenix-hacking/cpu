# CPU2 second backlog batch

This batch closes CPU02-V001, V003, V004, V010 and G005 with **4,696
complete-core interaction cells and 88,182 independent retirement comparisons**.
Production RTL is unchanged. Every program also has an independent permitted
data-access sequence, exactly-once accepted transactions, and final byte-memory
comparison. The observed consumer executes and retires once per cell.

## Measured products

| Requirement | Executed product | Cells |
|---|---|---:|
| V001 | Reachable dependency distance/producer stage × both source ports × all ten producer ALU classes × all ten consumer ALU classes × distinct/producer/other-source destination aliases | 4,200 |
| V003 | Arithmetic, branch, load-address, store-address and store-data consumers × applicable source ports (including both branch operands) × distances 1–4 × short/13-cycle response wait | 64 |
| V004 | All nine retained/WB/MEM address/data source pairs × request/response backpressure independently enabled × all seven legal byte/halfword/word lanes | 252 |
| V010 | All six branch conditions × ALU/load producer × both operand ports × taken/untaken × aligned/misaligned target, plus JALR low target bits and x0/distinct/source-alias link destinations; load producers have both response timings | 180 |
| G005 | Current validation of the two archived wrong-WB-priority RTL failures and their passing unmodified repair control | 2 paired witnesses |

The 4,696 count includes only the new interaction programs. The two reused
failure/repair witnesses are separately named in `results.json`; they are not
newly discovered production bugs. The two new observer-negative runs also do
not contribute positive coverage.

### Reachability and interpretation

For V001, distance counts the producer-to-consumer instruction separation.
With one MEM slot and one WB slot, a distance-one ALU producer can be in MEM,
WB, or already retired when its consumer executes. At distance two, WB and
already retired are reachable. At distances three and four, the producer
has already retired. A farther producer cannot occupy one of the two older
pipeline slots while all intervening instructions retain their in-order ages.
The latter cases use the retained operand. Explicit instruction-request holds
select later producer positions; the real forwarding selection is measured
at the identified consumer's execution edge and independently checked against
the requested position. Both destination alias relationships are exercised.

For V003, address generation uses rs1 and store data uses rs2. Arithmetic uses
either port; branches use either or both. A short response is the shortest
supported external-memory timing, not an L1-cache-hit claim. The longer cases
must observe at least thirteen pending-response cycles. Immediately adjacent
consumers must observe a real load-use interlock.

For V004, different producers supply address and data in the mixed WB/MEM
cases. A single slot cannot hold two distinct producers, so both-WB and
both-MEM cases intentionally alias the address/data source register. Their
stored value is the actual address-producing result. All other pairs use
separate source registers. Request and response stalls are independent; held
payload and exactly one accepted architectural write are checked.

For V010, an untaken branch does not fault merely because its encoded target
is misaligned. Taken misaligned branches and JALR targets trap precisely and
cannot issue the younger store. JALR target bit zero is cleared; bit one
determines the remaining alignment fault. The independent interpreter checks
next PC, link value, trap information and all retirement fields. Response
latency is crossed only for load producers, avoiding duplicate ALU cases.

## Construction and controls

`cpu02_interaction_tb.sv` is mechanically generated from the canonical CPU2
testbench's endpoint/reference/checker prefix plus `cases.sv.inc`. The checker
regenerates and compares that exact text. Neither testbench forces DUT state
or uses the DUT ALU/decoder as its arithmetic oracle.

The `CORRUPT_STAGE` and `MUTATE_TRACE` controls must fail with their exact
intended diagnostics and matching Verilog stop, with no unrelated error or
success banner. Compilation input maps, top/configuration, source fingerprints,
raw-log hashes, command records and executable fingerprints are bound and
checked. Twenty-six damaged-evidence controls exercise missing/duplicate cells,
false timing witnesses, appended or misleading errors and changed provenance
fields. Each program's comparison count is reconciled with its exact generated
instruction/control path and the campaign total; the summary is not trusted alone.

The [first-batch forwarding archive](../backlog/README.md) is revalidated in
full to support G005. It retains actual isolated RTL mutations, precise failure
logs, arbitrary-value cone counterexamples and the unmodified passing control.
Its source is unchanged; those tests are reused rather than labelled fresh.

All new programs use deterministic finite enumeration, so a random seed is not
applicable. The complete timing configuration is encoded in each cell and the
source-bound loop inventory. The reused G005 RTL controls are also deterministic;
their exact command, compiled source, tool version and failure/repair outcomes
remain in the original archive.

## Commands

```sh
python3 cores/cpu02/verification/backlog2/run.py run --jobs 2
python3 cores/cpu02/verification/backlog2/run.py check
python3 cores/cpu02/verification/backlog2/test_archive.py
```

Fresh simulation uses the project's Verilator installation and C++20.
Checking the committed archive uses ordinary Python only and does not require
the recorded original executable path to exist. This finite batch does not
close the remaining recovery, reset, resource-contention, inherited regression
or formal graduation obligations.
