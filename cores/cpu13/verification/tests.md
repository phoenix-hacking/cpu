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

## Supplemental per-program fusion guards

The canonical manifest remains 751 outcomes: 694 positives and 57 exact negatives. Its eight smoke controls cover seeds 1/42 and all four feature modes, with two independently checked programs per control. CPU13's smoke stimulus appends two eligible LUI/ADDI pairs before the inherited terminal event. For each fusion-enabled program, the scoreboard requires an accepted pair and live, independently checked completion on both member ports. Disabled runs require zero fusion events. Counters reset for every program; a first program's activity cannot satisfy the second program's gate.

The [supplemental helper](../../../tools/test-cpu13-fusion-smoke.py) first revalidates those eight canonical controls and their sixteen `CPU13_FUSION_EXERCISED` observations. It then executes or revalidates eight omission negatives: seeds 1/42 × decoded cache off/on × omission from program 1/2, with fusion enabled. `+CPU13_FUSION_SKIP_PROGRAM=1` or `=2` removes only the appended pairs from that program. Each negative must reach exactly `CPU13_FUSION_EMPTY`, produce no normal `CPU13_CHECKED` completion marker, and have the expected process exit. A program-2 rejection additionally requires the successful program-1 observation.

Every negative uses the corresponding canonical smoke options and current binary. Only its coverage output path is redirected to a private discard file before the omission argument is added. That file is deleted on completion or failure, and the rejection is recorded without positive coverage. The separate `evidence/fusion-smoke-guards.json` certificate binds source, binary, positive-control, command, log and result identities. These eight supplementary negatives do not alter the 751-outcome manifest or replace any original checker control. Final graduation requires the helper's `--validate` check and binds the certificate into G001.

## Reproduction

```sh
make bootstrap
make lint CPU=13 JOBS=1
make regress CPU=13 JOBS=1 CPU13_WORKERS=2
make coverage CPU=13
make report CPU=13
python3 tools/test-cpu13-fusion-smoke.py
python3 tools/test-cpu13-fusion-smoke.py --validate
bash cores/cpu13/verification/formal/bootstrap.sh
```

The formal README specifies the complete safety/cover entrypoint and its pinned tool regression. `tools/finish-cpu13.py --write --bind` accepts graduation only after every canonical simulation, inherited baseline bin, exact negative, supplemental fusion guard, finite interaction, required proof and measured configuration revalidates against the current sources. `tools/finish-cpu13.py` then recomputes those records again and rejects stale or edited certificates. `make qualification CPU=13 JOBS=1 CPU13_WORKERS=2` runs the complete sequence, including formal execution and final graduation validation.

The GitHub CPU13 workflow partitions the same manifest into disjoint, exhaustive simulation groups. Its aggregate job downloads the raw artifacts, checks their current provenance, merges positive coverage and executes the same qualification gates. A passing subset never creates a complete-stage certificate.
