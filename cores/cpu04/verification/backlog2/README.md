# CPU4 second interaction campaign

This archive closes the existing CPU04-V001, V003, V006 and V007 rows. It adds
three whole-core instruction products and a timer peripheral product. No
production RTL change or newly discovered RTL defect is claimed.

| Existing row | Executed product | Checked cells |
|---|---|---:|
| V001 | Six CSR forms × four rd/source-field suppression combinations × fifteen address/type representatives × four value classes × M/U origin | 2,880 |
| V003 | Four raw previous-mode encodings × four MIE/MPIE combinations for valid return and nested software save/restore; the two reachable U-mode illegal-return interrupt states | 34 |
| V006 | Seven nonempty pending-source masks × all eight local enable masks × global enable × M/U origin × coincident synchronous load fault | 448 |
| V007 | Five counter boundaries × three compare-half write orders × three wrapped compare offsets × running/stopped counter × three response-hold lengths | 270 |

The CSR representatives distinguish ordinary RW state, WARL status and interrupt
fields, vector and exception-PC alignment, counter access, fixed read-only
fields in writable CSR address space, architecturally read-only addresses and
unsupported addresses. The four register values are zero, one, all ones and
`a55a5aa5`; immediate operands use their legal five-bit representatives. Both a
zero source register field and a nonzero register containing zero are executed.
The unchanged independent architectural model checks every retiring instruction
and the entire CSR state on every observation edge. Illegal access checks also
require the exact faulting PC and cause. The prior PMP-specific archive remains
the exhaustive permission/lock product; these CSR rows do not duplicate it.

MRET tests execute real instructions. Reserved MPP encodings are tested as raw
WARL inputs and map to the supported U mode. Legal returns check mode, MIE,
MPIE, MPP and MPRV. Nested traps save and restore `mepc` and `mstatus` through
software. After a real MRET into U, MPP is zero and MPIE is one, so only the two
MIE values are reachable for the subsequent illegal U-mode MRET; impossible
nonzero MPP or zero MPIE states are not invented as separate passing cases.
The CSR product also checks prohibited U CSR accesses. Current native CPU4
UVM evidence retains the WFI privilege and other architectural integration
controls under `../backlog/integration/`.

Interrupts are asserted after a real data request has been accepted and while
its response remains outstanding. Each cell checks either one correctly
prioritized interrupt after the older load completes, continued execution with
interrupts disabled, or the older synchronous fault with no younger register
write. Sources are independently enabled, so pending-but-disabled higher
priority sources cannot hide an enabled lower source. The peripheral timer is
an independent edge-by-edge model of the 64-bit counter and split compare
registers; it checks intermediate half-written comparisons, wrap, suppression
of an autonomous tick on time-register writes, pre-acceptance read values and
stable held responses. Compare offsets use modular 64-bit arithmetic, including
zero-minus-one and maximum-plus-one.

The deliberate retirement observation corruption must fail exclusively at
`CPU04_DIFF`. A separate compiled RTL copy changes timer `>=` to `>` and must
fail at the exact timer-level diagnostic. The latter is a test mutation, not a
production defect. Negative output never contributes functional cells.

```sh
python3 tools/cpu04-07-backlog2.py run --cpu 4 --jobs 2
python3 tools/cpu04-07-backlog2.py check --cpu 4
```

`results.json` binds the actual simulator inputs, persisted pre-build input
receipts, compiler/link commands and logs, executable identities, raw run logs,
exact cell identities and saved timer mutant. `check` needs Python and the
committed files; it does not use build directories. The other twelve open CPU4
rows, general formal qualification and full graduation remain open.
