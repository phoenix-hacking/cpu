# CPU11 executable verification map

The canonical source lists, commands, seeds, counter gates and exact negative
identifiers are in [sources.json](sources.json). Every suite runs against this
stage's actual core or named unit. Shared components are explicit dependencies;
passing an earlier core is never substituted for running CPU11.

| Tier | Independent checks | Mandatory exercised work |
|---|---|---|
| `fast` | SV ISA interpreter, independently authorized visible stores, transport identity, cross-policy final architectural state | 75 programs per timing campaign; 50 comparisons of all integer/FP registers, non-timing CSR state and architectural bytes across the three memory policies |
| `inherited` | Complete inherited RV64IMAFDC instruction, exception and CSR corpus on CPU11 | 23 directed program variants under four seed/delay configurations; pinned independent FP vectors |
| `smp` | Two per-hart token/version/byte ledgers, independent ISA interpreters, global coherent memory and ownership model | Real M/S/U two-hart software, atomics, IPI, remapped data/code, acknowledged remote fences; all three memory policies and two timing configurations |
| `frontend` | Independently driven registered-retirement boundary on the real basic frontend | IRQ drain ending with newly visible prefixes of one and two retirements, plus older committed-PC fallback; exact injected PC and one-shot ownership |
| `unit` | Independent circular ROB/PRF lifetime and architectural state model | Integer/FP exhaustion, held requests, stale completion after reuse, nested recovery, all legal dispatch prefixes, inclusive load replay and event-priority cases |
| `lsq` | Exact independent byte-address and producer-age model | Conservative/blind/Store-Set modes, 435 aligned width/offset combinations, 28 store-width/load-type cells, overlap classes, split readiness, aliases, permission failures, predictor lifetime/aging/collision, snoops and late transport |
| `cache` | Independent backing bytes captured at lower request acceptance, dynamic waiter ledger | MSHR merge, hit under miss, killed subsets, generations, local-write/invalidation races, output stalls, capacity, failed fills and reset |
| `uvm` | Accellera UVM constrained transactions, passive bus/retirement/execution/memory monitors, independent SV architectural and byte-age scoreboards | All inherited profiles, memory scenarios under all policies, random request/response/commit stalls, reset, measured covergroups and exact checker negatives |

## Architectural memory profiles

The actual instruction bytes live in
[the CPU11 program package](../tb/cpu11_program_pkg.sv). Profiles 0–14 inherit
the prior scalar/privileged/FP and scheduling tests. New profiles 15–24 exercise
unrelated loads behind unknown stores, violating loads with dependent chains,
mixed-byte forwarding, separate address/data readiness, learned dependence,
fences/atomics/device accesses, MSHR pressure, branch recovery, precise faults
and distinct virtual addresses mapping the same physical bytes. Profiles 25–29
also run on CPU11 as architectural baselines for CPU12's wider implementation.

The fast suite emits `CPU11_EXPERIMENT` records with cycles, retired
instructions, load forwarding, replay, learned waits, misses, merged consumers
and peak MSHRs. Timing counters are measurements; exact architectural
comparisons exclude only the cycle counter. Prediction changes cannot excuse a
wrong register, byte, exception or instruction count.

## Memory and coherence oracle

The single-hart memory oracle separates the committed ISA byte image from
externally authorized effects. A store must belong to the independently decoded
oldest instruction before it can become externally visible. A speculative read
cannot overwrite the reference value for an atomic operation. Every load,
translation, execution result and replay is identified by its dynamic token.

The multicore adapter replaces the older one-pending-operation assumption with
per-token ownership. Each load captures an independently computed coherent
word plus exact older-store byte contributions. Remote writes invalidate live
load observations; a discovered dependence must replay before retirement.
Atomic values and SC outcomes come from the independent global serialization
and reservation model. The global model also checks every fabric value and
MSI permission pair. The architectural interpreter never uses the DUT's load
result as its expected value.

## Negative experiments

The normal checker must reject each declared corruption at its exact fatal
identifier: architectural value, dependent source value, forwarding byte age,
replay cutoff, LSQ byte overlap, stale learned-producer release, premature PRF
reuse and leaked recovery ownership. A timeout, unrelated assertion, missing
counter or simulator crash does not count as a successful negative. Negative
runs do not contribute positive coverage.

## Reproduce and assess

```sh
make regress CPU=11 JOBS=2
make coverage CPU=11
make report CPU=11
make coverage-audit
make graduation CPU=11
```

The final command is intentionally strict. See
[requirements.json](requirements.json) for every original mandatory scenario
and additional graduation obligation. A passing executable campaign does not
close unmeasured interactions, reduced formal proofs, Linux qualification or
physical implementation. See the [implementation contract](contract.md) for
cache ownership, blocking lower transport, speculative effects and reset scope.
