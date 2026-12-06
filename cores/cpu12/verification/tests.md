# CPU12 executable verification map

[sources.json](sources.json) is the canonical inventory of every source, unit,
program, seed, expected counter and checker-negative identifier. CPU12 owns its
core, frontend, predictor, aligner and test entry points. It explicitly reuses
CPU11's generic backend, memory machinery and independent architectural models.
All inherited behavior is executed again on the four-wide CPU12 core.

| Tier | What is checked independently |
|---|---|
| `fast` | 75 actual programs per timing configuration, precise retirement and 50 cross-policy architectural comparisons |
| `inherited` | The complete 23-variant RV64IMAFDC, privilege, FP and exception corpus on CPU12 |
| `smp` | Actual coherent two-hart M/S/U software, atomics, remote mapping/code updates, IPI and fences, with tokenized speculative-memory oracles |
| `unit` | Four-wide generic backend: all fault lanes, accepted prefixes, intra-bundle integer/FP dependencies, physical-register pressure, multi-lane retirement and inclusive replay |
| `lsq`, `cache` | CPU11 memory units' exact byte-age, dynamic lifetime, generation and accepted-transport obligations |
| `wide` | Independent byte-level aligner: all 128 offset/length layouts, all four fault lanes and 768 permission-hole cases |
| `predictor` | Independent base/tagged/indirect/RAS model, immutable lookup-context training, all provider/counter/usefulness states, allocation and aging, and 36 RAS action/depth cells |
| `frontend` | Independent byte array, architectural PC, FTQ queued/backend/committed/retired ownership and request generations under randomized prefix acceptance, delayed refills and recovery |
| `uvm` | Accellera UVM architectural/version/memory scoreboards plus four-lane functional coverage and a separate public-event FTQ lifetime ledger |

## The fetch ownership boundary

A decoded instruction owns its FTQ metadata before dispatch. Dispatch transfers
that ownership into the backend. The raw commit event marks an irrevocable
consumer; the later registered retirement observation releases it. Recovery
removes only the correct uncommitted suffix. Neither a redirect nor a full fault
flush may free committed metadata before the retirement observer has consumed
it.

Metadata allocation epochs and fetch transport epochs are distinct. A retained
FTQ region may keep its original metadata epoch while an override advances the
transport epoch for replacement requests. The independent monitors validate
each identity at its own interface. Stale responses cannot become current
instructions or train a newly allocated predictor owner.

## Precise four-wide behavior

The aligner independently reconstructs instruction bytes and every PC across
mixed 16-/32-bit boundaries. A 32-bit instruction beginning at byte 14 consumes
the next region's first halfword. The following region must continue after that
halfword. The backend checks every lane's youngest older source mapping and
accepts only a legal resource prefix. The retirement oracle independently
executes each original instruction, including faults and instruction counters.

Four-wide buffering and dispatch do not imply four words of external fetch
bandwidth or four sustained retirements per cycle. The bounded implementation
retains the shared result port and serialized lower transport declared in the
[contract](contract.md); burst width and measured work are reported separately.

## Coverage and negative checks

The aligner and predictor report explicit measured cell masks. These close the
named layout and RAS subsets; they do not automatically close larger products
such as provider × tag × usefulness × allocation/aging. Every original full
cross remains in [requirements.json](requirements.json).

Dedicated negative runs corrupt real sampled FTQ allocation/refill observations
and must fail the same normal lifetime/epoch guards. Full-core UVM negatives
also corrupt architecture, source values, forwarded-byte age, replay cutoff and
FTQ reuse. The runner rejects missing intended failures, unrelated failures and
negative-run coverage.

```sh
make regress CPU=12 JOBS=2
make coverage CPU=12
make report CPU=12
make coverage-audit
make graduation CPU=12
```

Graduation remains blocked while any mandatory requirement or interaction is
open. The [stage plan](../verification.md) retains the complete recovery,
permission, prefetch, predictor and reset obligations.
