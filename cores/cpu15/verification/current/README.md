# Current CPU15 qualification index

The executable entrypoint is:

```sh
make -f cores/cpu15/current.mk validate
```

It independently revalidates each named source-bound campaign and checks the
aggregate certificate against the exact current companion files. Use `report`
to regenerate this index only after all campaigns pass. Use the individual
Make targets to execute new simulations or proofs. `verify` executes every
listed campaign before writing the index.

This index keeps results at their actual boundaries: component tests,
instruction-executing explorer tests, full-core architectural tests, reset
tests, and bounded adapter proofs are not interchangeable correctness counts.
Every campaign contains an intentional real-RTL mutation or retained exact
checker negative. An archive validation result rechecks previously executed
products; it is not a new simulation or external execution attestation.

The original CPU15 requirements and CPU14 graduation inputs are preserved.
Those historical source-bound inputs include the original root README and
curriculum manifest, which predate the CPU15 implementation. The current
[status](../../../../CPU15_STATUS.md) and [remaining obligation ledger](remaining.json)
are the maintained progress views. Historical `not_implemented` metadata must
not be interpreted as the state of these later scoped implementations.

`graduation` deliberately reports the outstanding full-stage obligations and
returns nonzero. Passing current campaigns cannot silently graduate CPU15.
The supplement describes finite verified behavior and names remaining work
without weakening or replacing an original requirement.
