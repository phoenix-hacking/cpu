# CPU8 G007 explicit store-readiness and full-redirect evidence

The prior archives did not establish two exact G007 clauses. CPU8's fourth
backlog executed its conservative memory matrix, while the separate four-state
store readiness matrix ran only for CPU9. Prior CPU8 queue tests covered full
completion-hole products and precise faults, but did not explicitly require a
full registered queue on the same branch-redirect and dispatch-offer edge.
The frozen parent supplement README's broad claim that these interactions were
already inherited is superseded by this precise mapping. Its immutable bytes
are preserved because the earlier frontend/proof and lesson receipts bind them.

This supplement executes the unchanged production CPU8 backend with four and
the default eight entries. It derives its SystemVerilog accepted-program observer
from the existing reviewed fourth-backlog scaffold. The derivation is exact and
checked by the archive validator. The observer independently tracks accepted
instruction order, source producers and values, all integer/FP architectural
state, serial authorization, response ownership, retirement and killed work.
The DUT is never forced, and DUT helper functions never supply expected values.

## Explicit products

| Product | Four entries | Eight entries |
|---|---:|---:|
| Actual decoded `sd x2,0(x1)` with independently committed/pending address and data, both completion orders when both are pending, 0/1/7 waits, success/branch-kill | 30 | 30 |
| Every physical head × every branch age × all completion masks of the other entries × 0/1/2 offered dispatches × stalled/enabled retirement | 768 | 49,152 |

The store checker observes each source's actual ready bit and compares it with
that source's independently tracked producer. Committed old values differ from
pending producer values. The two source identities and captured values are
checked before, between and after completions; actual serial issue and retired
memory metadata must carry the independent address/data pair. A ready store
behind an unresolved branch cannot issue, and a squashed store has no accepted
serial request or architectural memory effect.

The recovery checker first observes a full queue and blocked offered dispatches.
It then requires full registered occupancy and a branch redirect on the same
sampled edge, with both offered lanes rejected even when retirement or squash
would free space. The exact older prefix survives; completed and incomplete
younger owners are killed. Every slot and architectural destination is reused
before any outstanding killed responses are drained. New owners must remain
intact and retire exactly once. This includes all other-entry completion masks,
including holes, and all physical wrap positions in both geometries.

The tagged execution environment can retain several operations for a physical
port and return their responses under test control. This checks the backend
interface and does not claim simultaneous physical MDU execution, ISA arithmetic
semantics, or a speculative external memory device. Earlier actual-unit, whole
core, privilege, memory-order and SMP archives remain separate prerequisites.

## Independent failure controls and archive validation

One run corrupts only the observed address readiness and must stop exclusively
at `B7_ADV_STORE_CAPTURE`. A second corrupts the observed redirect predicate and
must stop exclusively at `B7_ADV_RECOVERY`. Each fails before any positive cell
marker; negatives never contribute coverage. These are observer controls, not
claims that production RTL contained those defects.

The parser independently enumerates every product key and rejects missing,
duplicate or foreign keys. Markers are emitted only after all surviving work has
drained and passed the independent ledger. Positive logs bind canonical complete
source/build/run commands, compiler and binary identities, observed counters and
the complete key-inventory fingerprints. Portable review requires ordinary
Python and these committed artifacts, with no simulator or private build tree.

```sh
python3 tools/cpu08-backlog7-adversarial.py run --jobs 2 --verilator /path/to/verilator
python3 tools/cpu08-backlog7-adversarial.py check
python3 tools/cpu08-backlog7-adversarial.py self-test
```
