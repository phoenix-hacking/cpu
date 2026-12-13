# CPU4 protection and checker qualification

This evidence closes CPU04-V004, CPU04-V005 and CPU04-G003 for their declared
finite contracts. It combines independent permission checks, real CSR lock
programming, full-core execution and passive external-request monitoring.

## Permission and lock matrices

The dedicated boundary bench checks 1,928,448 access combinations and 48 locked
CSR cases. Its independent oracle uses explicit byte intervals rather than the
RTL's NAPOT decoder. It covers all 16 PMP entry positions; optional later
permissive matches; OFF, TOR, NA4 and NAPOT geometries; six legal permission
encodings; both lock values; M/U accesses; read/write/execute; six sizes including
invalid zero width; and 18 addresses around interval and physical-address limits.

Each configuration emits its actual 648-bit checked-cell mask after all
comparisons succeed. The archive checker requires every group and every bit;
a completion total alone is insufficient. CSR tests additionally verify that
locked TOR protects its predecessor's address and that reset clears locks.

The separate original unit suite contributes 4,752 byte-wise edge groups,
3,264 first-entry / match-count priority cells and 96 lock-write cells. The
priority product covers every legal first-entry and number-of-matching-entries
combination. Both locked and unlocked writes use the real CSR path. This suite
completed 18,249 independent checks, including existing peripheral/fabric checks.

## Full-core qualification and controls

The native UVM suite was rebuilt from CPU4's self-contained folder. All twelve
positive runs passed, with 102/102 defined ordinary bins observed in positive
runs only. The PMP programs configure CSRs with real instructions, exercise
protected M/U behavior and use a passive bus monitor that rejects a denied
store appearing externally. The tests also attempt writes to locked PMP state.

The three required UVM controls fail exclusively at `CPU04_DIFF`,
`CPU04_DENIED_STORE`, and `CPU04_MMIO_OWNER`. Their negative runs retain no
coverage databases. A separate isolated RTL mutation removes PMP byte-range
containment and is rejected at `CPU04_PMP_BOUNDARY`. These are intentional test
variants; production RTL was not changed by the experiments.

```sh
export VERILATOR_SOLVER="$PWD/.tools/python/bin/z3 --in"
python3 tools/cpu04-07-backlog.py run --cpu 4
python3 tools/cpu04-backlog-integration.py run
python3 tools/cpu04-07-backlog.py check --cpu 4
python3 tools/cpu04-backlog-integration.py check
```

The two `results.json` files bind all current stage inputs, validators, commands
and raw logs. Archive checks do not require the build directories. Formal
noninterference/progress, the remaining scenario crosses and overall CPU4
verification closure remain open.
