# Executable CPU13 campaigns

The authoritative ordered commands, sources, exact success/failure signatures and nonvacuity gates are in [sources.json](sources.json). The frozen [canonical baseline](canonical-baseline.json) prevents a later missing run or weaker acceptance threshold from being mistaken for graduation.

## Inheritance

[inherited-map.json](inherited-map.json) maps every original CPU12 canonical command. The actual CPU13 full-core, UVM, coherent two-hart, snoop/replay, changed-frontend and inherited prefetch-ablation fixtures execute with fusion/cache disabled, fusion only, cache only and both enabled. Shared unchanged component fixtures remain identified as such. The CPU13-local adapters preserve the independent ISA, memory, byte provenance, lifetime, FTQ, side-effect and original coverage checks, while explicitly observing the fused request and both results.

Every original UVM covergroup definition is compared with the CPU13 copy. Positive databases must agree on the complete bin inventory, hit every ordinary goal in aggregate and have zero illegal-bin hits. The raw databases are retained losslessly as gzip; both compressed artifact identity and the compression round trip are checked. Expected-failure runs never enter the positive merge.

## New fixtures

| Tier | Actual DUT and independent check |
|---|---|
| `fusion` | Actual matcher and fused executor; raw-encoding eligibility, immediate arithmetic and two-result ownership |
| `fusion-backend` | Actual reduced backend and fused unit; two original retirements, late step, dispatch prefixes, physical reuse and recovery cuts |
| `opcache` | Actual decoded cache; accepted-input resident/pending/context ledger, fresh decode equality and exact event/counter comparison |
| `decode-ablation` | Actual complete CPU13; ten workloads in four feature modes, two step settings and two memory delays, with exact independent original traces and state |
| `context` | Actual complete CPU13 and real Sv39/PMP/software synchronization; remaps, physical aliases, context changes, X revocation and first/trailing-halfword fetch faults |
| `capacity` | Actual default 4-set/2-way CPU13; 16/32/48 original loop-body instructions, four halfword offsets and four feature modes |

The positive seeds are 1 and 42. The new exact negative observations are synchronized stale decoded code, an actually accepted fused pair reported as one retired instruction, and a warmed translated-code result that incorrectly retains the pre-synchronization value. Each must fail at its declared checker and cannot pass through a timeout, unrelated assertion, missing mutation or positive marker.

[matrix-domains.json](matrix-domains.json) defines each finite Cartesian product, its causal exclusions, compiled witness source and canonical positive runs. Every configured seed independently covers the whole assigned product. The additional real-context groups are also documented in [context-domains.json](context-domains.json). [oracle-boundaries.md](oracle-boundaries.md) distinguishes independent architectural checking, fresh-decoder equivalence, supplied byte authorization and actual translation/protection execution.

## Reproduction

```sh
make bootstrap
make lint CPU=13 JOBS=1
make regress CPU=13 JOBS=1 CPU13_WORKERS=2
make coverage CPU=13
make report CPU=13
bash cores/cpu13/verification/formal/bootstrap.sh
```

The formal README specifies the complete safety/cover entrypoint and its pinned tool regression. `tools/finish-cpu13.py --write --bind` accepts graduation only after every canonical simulation, inherited baseline bin, exact negative, finite interaction, required proof and measured configuration revalidates against the current sources. `tools/finish-cpu13.py` then recomputes those records again and rejects stale or edited certificates.

The GitHub CPU13 workflow partitions the same manifest into disjoint, exhaustive simulation groups. Its aggregate job downloads the raw artifacts, checks their current provenance, merges positive coverage and executes the same qualification gates. A passing subset never creates a complete-stage certificate.
