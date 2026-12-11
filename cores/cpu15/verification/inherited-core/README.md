# Inherited single-hart full-core fixtures

The native CPU14 inherited corpus is mapped to the **actual CPU15 policy core**
through the same published adapter as the two-hart campaigns. The exact
program, independent oracle, seed, feature settings, positive gates and named
negative checker are retained. The log must identify one actual six-wide
CPU15 policy hart running the declared centralized, banked, clustered or
steered profile. The original source for the independent fixtures is unchanged.

The CPU15 value-prediction and runahead features are disabled for this
compatibility layer; CPU14-era operand promises, frontend prediction and
fixture-selected features remain available. This is not the selective-replay
qualification target. An inventory, build, or partial log earns no completed
tier credit. Only a corresponding accepted evidence archive counts.

```sh
python3 tools/cpu15-inherited-core.py inventory
# Run only an unvalidated tier. Existing receipts are revalidated, not rerun.
python3 tools/cpu15-inherited-core.py run --tier context --jobs 3 --workers 3
python3 tools/cpu15-inherited-core.py validate-archive --tier context
```

The `fast` and `inherited` tiers use the same binary but have distinct original
outcome contracts. Runs retain both the original requirement IDs and the
production CPU15 source hashes. The portable archives retain simulator logs
and provenance; archive validation launches no simulator or proof runs.

## Accepted results

- [Capacity and decode-cache pressure](capacity-evidence.zip): eight positive
  executions, two fixed seeds across all four delivery profiles.
- [Translated instruction identity and fetch faults](context-evidence.zip):
  eight positive executions and four exact stale-code checker negatives
  across all four delivery profiles. Both Sv39 context and translated fetch
  fault matrices use the original independent checker.
- [Decode acceleration and retirement equivalence](decode-ablation-evidence.zip):
  eight positive executions and four exact collapsed-retirement checker
  negatives across all four delivery profiles. The original decode/fusion
  comparisons and independent retirement model are unchanged.
- [Two-entry fetch queue, prefetch disabled](ablation-ftq2-pf0-ledger.json):
  32 positive executions across two seeds, four delivery profiles, and four
  fixture-selected fusion/op-cache combinations. The ledger pins the lossless
  raw archive. To verify an archive copy, put it beside the ledger under
  its recorded filename and run
  `python3 tools/cpu15-inherited-core.py validate-archive --tier ablation-ftq2-pf0`.
- [Two-entry fetch queue, prefetch enabled](ablation-ftq2-pf1-ledger.json):
  32 positive executions across two seeds, four delivery profiles, and four
  fixture-selected fusion/op-cache combinations. The ledger pins the lossless
  raw archive. Validate the archive with
  `python3 tools/cpu15-inherited-core.py validate-archive --tier ablation-ftq2-pf1`.
- [Full-core fast regression](fast-evidence.zip): all 64 positive executions,
  preserving the original seed, delay, fusion and decoded-op-cache settings
  and all four delivery profiles. The inherited-program tier remains
  separate even though it shares the compiled DUT.
- [Eight-entry fetch queue, prefetch disabled](ablation-ftq8-pf0-ledger.json):
  32 positive executions across both seeds, all four delivery profiles and
  all four fixture-selected fusion/op-cache combinations. Verify a raw
  archive with `python3 tools/cpu15-inherited-core.py validate-archive --tier ablation-ftq8-pf0`.
- [Inherited architectural program regression](inherited-evidence.zip): all
  64 original positive executions passed against the preserved independent
  oracle on CPU15 policy RTL, across all four delivery profiles. This is
  separate from the fast regression and the CPU15 speculation-active suites.
- [Eight-entry fetch queue, prefetch enabled](ablation-ftq8-pf1-ledger.json):
  all 32 original executions passed across both seeds and all four delivery
  profiles. The ledger pins the raw evidence archive. Verify it with
  `python3 tools/cpu15-inherited-core.py validate-archive --tier ablation-ftq8-pf1`.

See the [complete inherited compatibility scope](../INHERITED_COMPATIBILITY.md)
for the exact aggregate and what it does not close.
