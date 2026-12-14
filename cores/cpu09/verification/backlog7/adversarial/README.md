# CPU9 simultaneous dispatch, result and recovery qualification

This supplement closes a concrete gap in the original CPU09-G007 graduation
paragraph. Prior V002, V008 and V009 archives separately tested source timing,
nested branch recovery and stale owners. The explicitly simultaneous squash
matrix in the inherited shared testbench ran for CPU8, while the separate
recovery/dispatch matrix ran for CPU10. Their existence did not demonstrate
these products for CPU9. None of those source-bound archives is changed.

## Exact domain

The new testbench instantiates the unmodified production `cpu09_backend` with
four and eight entries. Every physical queue head crosses:

- Integer or FP source names, with committed/older/younger writer values that
  are independently required to differ.
- Three program orders: `older, producer, consumer, branch` (both survive),
  `older, producer, branch, consumer` (consumer killed), or
  `older, branch, producer, consumer` (producer and consumer killed).
- Each of the three source slots and zero, one or two offered dispatch lanes.
- Stalled retirement or an older same-name retirement on the first result
  edge. The older writer always precedes the younger producer.
- Four result schedules: producer broadcasts just before recovery; producer
  and branch contend with branch first; the same contention with producer
  first; or producer returns after recovery. In the final killed-producer
  case, its real accepted request returns only after all physical slots have
  been allocated to new owners.

This is 1,728 four-entry and 3,456 eight-entry cells (5,184 total). The first
producer-result edge can accept new consumers and retire the older same-name
writer. The following branch-result edge must suppress both dispatch lanes
and remove every newly accepted younger consumer. If the branch wins first,
the losing producer's endpoint retains its exact response until accepted; the
value either wakes a surviving consumer or is discarded with its killed
producer. All source versions, readiness and captured bits are checked after
every clock against an independent accepted-program ledger.

A killed producer with a surviving older consumer is unreachable under correct
program-order source selection: the source producer necessarily precedes its
consumer. The enumerated producer-killed order therefore kills both. This is
an architectural ordering fact, not a waived legal combination. An accepted
new dispatch on a redirect edge is also prohibited; offered lanes and their
rejection are measured explicitly, while accepted dispatch plus broadcast is
observed on the immediately preceding edge when capacity permits.

Before every cell, the physical queue completes at least one revolution. A
previously accepted and then squashed request supplies the single delayed
response used to select the desired arbiter phase. No invented unissued token
or duplicate response is used. After recovery, every slot and the affected
architectural name is reused; an independent ledger checks every surviving
and replacement retirement value and all architectural registers.

## Observer and traces

`adversarial_trace.sv` is a mechanically generated derivative of the previously
reviewed CPU9 backlog4 independent ledger. The generator checks every changed
anchor and the archive checker regenerates the derivative byte for byte.
`adversarial_cases.svh` supplies the new stimulus and the readiness, exact
survival, same-edge prefix and final architectural checks. DUT map/storage
fields are observed, but expected identities and values derive only from
accepted program order and external result payloads.

Each geometry archives three selected traces, one per age relation. They keep
accepted dispatch, actual endpoint issue acceptance, synthetic endpoint result
completion/presentation, common-bus acceptance, and retirement separate. The
parser checks unique lifetime phases, predecessor ordering and at least one
complete surviving lifetime in each trace. These are backend ownership
experiments with opaque numerical responses, not an execution-unit arithmetic
or full-ISA test; the inherited ISA/numerical suites remain prerequisites.

Two deliberate observer corruptions run in the same four-entry binary: one
flips a captured readiness observation and must fail only at `B7_ADV_CAPTURE`;
the other flips a retained-owner observation and must fail only at
`B7_ADV_SURVIVOR`. Each fails before a positive cell marker. These additional
controls do not replace the separately required actual premature-map-clear
and generation-comparison RTL mutants in the formal qualification.

## Reproduction

```sh
python3 tools/cpu09-backlog7-adversarial.py check
python3 tools/cpu09-backlog7-adversarial.py self-test
python3 tools/cpu09-backlog7-adversarial.py run --verilator /path/to/verilator --jobs 1
```

The first two commands need only Python and the committed archives. The last
command executes the source-bound Verilator campaign. Build receipts retain
all source hashes, exact generation/link commands, compiler identity, binary
digest and raw build logs. Run receipts retain exact commands, exit codes,
compressed logs and independently rederived observations. Negative controls
contribute no positive coverage.
