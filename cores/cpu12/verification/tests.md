# CPU12 executable verification map

[sources.json](sources.json) is the canonical inventory: **29 compiled tiers and
199 runs, comprising 181 positives and 18 intended checker failures**. The
original 146 runs, commands, tier settings and acceptance requirements are
preserved in [canonical-baseline.json](canonical-baseline.json); the additional
53 runs execute the complete finite products and matched measurements.

CPU12 owns its core, frontend, predictor, aligner and test entry points. It
explicitly reuses CPU11's generic backend, memory machinery and independent
architectural models. Inherited programs execute again on the actual four-wide
CPU12 core. Behavioral stimulus, memory models and architectural or predictor
oracles are SystemVerilog. Python tools validate provenance, compare emitted
states and calculate reports.

## Complete canonical inventory

The numbers below describe the declared executable inventory. A declaration
alone is not a passing result. The final qualification gate validates every
canonical log and its current build/run provenance before binding a requirement.
Both configured positive seeds must cover their own complete finite products.

| Compiled tier | Positive runs | Intended failures | Independent checks and scope |
|---|---:|---:|---|
| `fast` | 4 | 0 | 75 actual programs per timing configuration; independent retirement, side effects, exposed CSR state and 50 cross-policy architectural comparisons. |
| `inherited` | 4 | 0 | All 23 inherited RV64IMAFDC, privilege, FP and exception variants on the actual CPU12 core. |
| `uvm` | 102 | 5 | Accellera UVM architectural, source/version, byte-age, replay and public FTQ ownership scoreboards; raw positive-run functional coverage. |
| `cache` | 2 | 0 | Accepted cache transport, hit under miss, merge/kill races, generation reuse, write races, errors and reset. |
| `lsq` | 2 | 2 | Exact byte age, width/overlap, readiness, translation/permission, dependence prediction, replay and dynamic LFST lifetime. |
| `unit` | 2 | 2 | Four-wide backend allocation, accepted prefixes, integer/FP versions, resource pressure, precise fault lanes, recovery and retirement. |
| `smp` | 6 | 0 | Actual coherent two-hart M/S/U software, atomics, remote code/mapping updates, IPI, fences and tokenized memory checks. |
| `wide` | 1 | 0 | Independent byte aligner: 128 offset/length layouts, all four fault lanes and 768 permission-hole cases. |
| `predictor` | 1 | 0 | Retained natural-training predictor oracle, immutable saved contexts, providers/counters/usefulness, indirect targets and RAS behavior. |
| `frontend` | 3 | 2 | Retained natural port-driven byte/PC/FTQ/transport campaigns, beneficial/harmful backing corrections, interrupt drain and lifetime negatives. |
| `unit-small` | 2 | 0 | Retained frontend campaigns with FTQ=2 and actual backing latency=8. |
| `soc` | 6 | 0 | Coherent platform replay scenario with an actual peer store, held old load, squashed descendants and corrected final state. |
| `service-matrix` | 2 | 0 | 102 exact permission/context cells, including 18 SATP retirement/walker-response cases. |
| `ablation-ftq2-pf0` | 2 | 0 | Actual full-core FTQ=2, prefetch=0; 48 matched program/prediction/external-response cases per seed. |
| `ablation-ftq2-pf1` | 2 | 0 | Actual full-core FTQ=2, prefetch=1; 48 matched program/prediction/external-response cases per seed. |
| `ablation-ftq8-pf0` | 2 | 0 | Actual full-core FTQ=8, prefetch=0; 48 matched program/prediction/external-response cases per seed. |
| `ablation-ftq8-pf1` | 2 | 0 | Actual full-core FTQ=8, prefetch=1; 48 matched program/prediction/external-response cases per seed. |
| `predictor-matrix` | 2 | 2 | 1,108 finite predictor cells plus eight immutable outcome traces; exact metadata and restoration negatives. |
| `backend-matrix` | 2 | 0 | 832 finite four-lane/prefix/alias/resource/fault cells on the real shared backend and LSQ. |
| `frontend-matrix` | 12 | 4 | Six products per seed: layout 6,144; omitted control 50; controller 240; synchronization 46; checkpoint mapping 264; arbitration 12. |
| `frontend-reset-matrix` | 2 | 1 | 147 accepted-lookup/active-consumer/reset cells at actual backing latency 8; exact lookup-owner negative. |
| `frontend-owner-l1` | 2 | 0 | Actual backing latency 1: 3 complete override/ownership cells per seed. |
| `frontend-owner-l2` | 2 | 0 | Actual backing latency 2: 9 complete override/ownership cells per seed. |
| `frontend-owner-l3` | 2 | 0 | Actual backing latency 3: 15 complete override/ownership cells per seed. |
| `frontend-owner-l4` | 4 | 0 | Actual backing latency 4: 21 complete override/ownership cells per seed. Also both 396-cell joint-cursor runs. |
| `frontend-owner-l5` | 2 | 0 | Actual backing latency 5: 27 complete override/ownership cells per seed. |
| `frontend-owner-l6` | 2 | 0 | Actual backing latency 6: 33 complete override/ownership cells per seed. |
| `frontend-owner-l7` | 2 | 0 | Actual backing latency 7: 44 complete override/ownership cells per seed. |
| `frontend-owner-l8` | 2 | 0 | Actual backing latency 8: 51 complete override/ownership cells per seed. |
| **Total** | **181** | **18** | **199 canonical runs; all 29 tiers required.** |

The ordinary `unit-test` target is a useful subset. The full `regress` target
uses every entry in the canonical manifest, including the added service,
backend, frontend, predictor, owner and ablation matrices. A passing subset
cannot substitute for full stage qualification.

## Original interaction requirements

The exact ordered axes, all legal cells, explicitly explained exclusions,
canonical positive run names and compiled witness sources are recorded in
[matrix-domains.json](matrix-domains.json). The following table maps every
original V requirement to its complete declared scope; it does not combine
incomplete seeds or replace a product with marginal coverage.

| Requirement | Legal cells | Product and implementation boundary |
|---|---:|---|
| `CPU12-V001` | 396 | Joint occupancy × simultaneous R/D/F/P relation pattern × physical wrap × actual fetch/provider/dispatch/retirement pressure. |
| `CPU12-V002` | 6,144 | All length patterns × branch masks × halfword starts × independently derived crossing × every legal first-taken position; conditional and direct variants. |
| `CPU12-V003` | 203 | Agreement, beneficial/harmful override, recovery-stale and consumed-stale return × actual latency 1..8 × physical-slot reuse × younger depth. |
| `CPU12-V004` | 160 | 96 table-transition cells plus 64 independent raw-history folding cells. |
| `CPU12-V005` | 96 | 48 predictor repair cells plus 48 real frontend checkpoint/recovery mapping cells. |
| `CPU12-V006` | 36 | Indirect target fanout 1/8/65 × context × BTB/indirect hit relation × target mismatch. |
| `CPU12-V007` | 1,080 | 864 independent RAS/action/depth/repair cells plus 216 real frontend checkpoint mappings. |
| `CPU12-V008` | 50 | Five omitted control types × ascending/descending accepted-owner response order × 0..4 younger prefetched regions. |
| `CPU12-V009` | 12 | New/resident/outstanding request classification × optional capacity × demand arrival × causally required arbitration winner. |
| `CPU12-V010` | 48 | Six page conditions × demand/prefetch × bare/Sv39 × discarded/eventual-demand path. |
| `CPU12-V011` | 100 | 54 actual service synchronization cells plus 42 frontend representation/phase/context cells and 4 committed-boundary overlaps. |
| `CPU12-V012` | 832 | Lane 0..3 × accepted prefix 0..4 × eight integer/FP alias graphs × six shortage/fault conditions, with explicit incompatible-resource exclusions. |
| `CPU12-V013` | 240 | Degree 0..4 × external pressure 2/3 × accepted-flight count 2/3 × confidence 0..3 × timely/late/useless same-request outcome. |
| `CPU12-V014` | 147 | Actual backing age 0..8 × response class × active consumers × current/obsolete epoch × cold-reset duration 1/2/4. |
| **Total** | **9,544** | **All 14 original finite interaction requirements; each configured positive covers its whole group.** |

[The preparation and ownership notes](matrix-preparation.md) distinguish
natural execution from explicitly prepared legal local transitions.
[The owner-matrix analysis](owner-matrix.md) explains joint cursor legality,
actual backing timing, physical reuse and the cold-history exclusions.

`tools/stage-qualification.py` reconstructs each Cartesian product from its
ordered axes and exclusions. Each configured positive run must emit exactly
its required cells, once each, after positive independent checks. Missing,
duplicate, unexpected, malformed or unbound witnesses fail validation. Each
witness source must be among the actual compiled and hashed inputs. Negative
runs contribute no positive matrix evidence.

### FTQ ownership and predictor timing

A decoded instruction owns its FTQ metadata before dispatch. Dispatch
transfers that reference into the backend. Raw commit marks an irrevocable
consumer; the later registered retirement observation releases it. Recovery
removes only the permitted uncommitted suffix. Committed metadata must survive
until its registered observer has consumed it.

The joint cursor checker reconstructs R, D, F and P from the same accepted-event
history and samples all four on one edge. It crosses the resulting simultaneous
relation pattern with occupancy, actual physical wrap and a genuinely stalled
boundary. Pairwise cursor observations are not a replacement for that joint
product. Physical same-slot reuse also counts as circular search wrap.

Every backing response must match a real accepted lookup's token, epoch, PC
and exact due cycle for the compiled latency. A reused physical slot must have
a real replacement owner. Recovery-stale and consumed-stale outcomes are
separate cases: the latter first creates an actual decoded reference before
the old backing result arrives. Neither case may redirect, overwrite metadata
or train a replacement owner.

Metadata allocation epochs and fetch transport epochs are distinct. A retained
FTQ region may keep its original metadata epoch while an override advances the
transport epoch. The monitors validate each identity at its own interface.
Cold reset jointly cancels old lookup/transport ownership; cleared responses
are not reinjected and counted as fresh returns.

### Four-wide behavior and synchronization

The byte oracle reconstructs all instruction bytes, lengths and PCs across
mixed 16-/32-bit boundaries. A 32-bit instruction beginning at byte 14 consumes
the next region's first halfword, and subsequent delivery must continue after
that halfword. Layout cells additionally check all four actual aligner outputs,
the exact first-taken prefix and the first target instruction.

The backend checks each lane's youngest older source and accepts only a legal
resource prefix. The retirement model independently executes each original
instruction, including exceptions and exposed architectural state. Four-wide
buffering does not imply four external fetch words or four sustained
retirements per cycle; the shared result and serialized lower transport
limits remain as declared in the [contract](contract.md).

Actual retired FENCE.I, SFENCE.VMA and SATP instructions establish the service
invalidation boundary. The frontend matrix separately crosses that boundary
with held, accepted, returned, refilled, decoded, backend and committed
representations. This is an explicit composition of checked interfaces.

## Matched frontend measurements: G003

The ablation fixture runs the actual CPU12 core at FTQ depths 2/8 and prefetch
disabled/enabled. Each of those four compiled configurations runs the same
eight programs with prediction disabled/enabled and fixed external response
delays 0/7/31, using both canonical seeds. There are **384 measured observations**
and **192 configuration cells**, each backed by both seeds.

| Profile | Immutable program |
|---|---|
| 8 | Register versions |
| 15 | Independent loads |
| 16 | Violating loads |
| 19 | Learned memory dependence |
| 21 | Miss pressure |
| 25 | Wide register versions |
| 26 | Branch positions |
| 28 | Instruction lookahead |

Every retirement record is checked by the independent SV ISA model. The
report compares all 32 integer and 32 FP registers, the complete exposed CSR
state, exact architectural byte map, terminal PC and retirement-record count
across all 24 configurations per program/seed. Only `mcycle` is normalized.
The raw `retired` observation includes the single checked terminal trap record;
architectural IPC excludes that terminal event. Cycle comparisons use the
actual measured cycles and preserve gains, neutral cases and regressions.

Eight separate predictor traces each contain 256 actual lookup/outcome
observations. Static, fast and backing correctness use explicit denominators
and remain separate from full-core throughput. Useful/late prefetch counters
count observations; dividing them by request count is not per-request accuracy.

[report-frontend-experiments.py](report-frontend-experiments.py) revalidates the
canonical logs, exact commands, compiled configurations, complete matched
inventory and full architectural equivalence. Its synthetic sensitivity
fixtures test report parsing only and never count as processor evidence.

## Exact checker negatives: G002

Each negative corrupts a sampled observation while retaining the same actual
DUT and independent positive oracle. Standalone negatives must exit with
status 1, exactly one configured simulator fatal and its matching Verilog
`$stop`. The pinned UVM fatal action calls `$finish`, so UVM negatives instead
require normal exit status 0, the exact configured `UVM_FATAL` identifier and
the required severity summary. The runner rejects missing intended failures,
unrelated simulator/UVM failures and any completed-positive campaign marker.

The qualification gate also requires the current positive control built from
the same binary. Expected-failure runs are excluded from positive raw coverage
and matrix closure.

| Canonical negative | Tier | Required checker identifier |
|---|---|---|
| `arch-checker-negative` | `uvm` | `CPU12_ARCH_VALUE` |
| `source-checker-negative` | `uvm` | `CPU12_SOURCE_VALUE` |
| `byte_age-checker-negative` | `uvm` | `CPU12_BYTE_AGE` |
| `replay-checker-negative` | `uvm` | `CPU12_REPLAY_CUTOFF` |
| `ftq-checker-negative` | `uvm` | `CPU12_FTQ_REUSE` |
| `byte-overlap-unit-negative` | `lsq` | `CPU11_LSQ_OVERLAP` |
| `lfst-lifetime-unit-negative` | `lsq` | `CPU11_LSQ_LFST_LIFETIME` |
| `lifetime-unit-negative` | `unit` | `CPU11_BACKEND_LIFETIME` |
| `recovery-leak-unit-negative` | `unit` | `CPU11_BACKEND_RECOVERY_LEAK` |
| `early-ftq-reuse-negative` | `frontend` | `FRONT_FTQ_EARLY_REUSE` |
| `obsolete-refill-negative` | `frontend` | `FRONT_OBSOLETE_REFILL` |
| `predictor-matrix-negative-metadata` | `predictor-matrix` | `PREDICTOR_LOOKUP_METADATA` |
| `predictor-matrix-negative-restore` | `predictor-matrix` | `PREDICTOR_MATRIX_RESTORE` |
| `matrix-byte-negative` | `frontend-matrix` | `CPU12_LAYOUT_ALIGNED_BYTES` |
| `matrix-control-negative` | `frontend-matrix` | `CPU12_CONTROL_TRANSITION` |
| `matrix-mapping-negative` | `frontend-matrix` | `CPU12_FRONTEND_CHECKPOINT_MAPPING` |
| `matrix-arbitration-negative` | `frontend-matrix` | `CPU12_ARBITRATION_OFFER` |
| `matrix-lookup-negative` | `frontend-reset-matrix` | `CPU12_BACKING_ACCEPTED_LOOKUP_OWNER` |

## Reproduction and freshness

Run from the repository root:

```sh
make bootstrap
make qualification CPU=12 JOBS=1
make coverage-audit
make graduation CPU=12
```

`qualification` executes the full canonical regression, merges positive UVM
coverage, records the campaign and invokes `tools/finish-stage.py --write
--bind`. It binds the original requirements only after the entire campaign,
raw ordinary/illegal coverage, every finite product, exact checker controls,
inherited execution and G003 measurements pass together. `graduation`
recomputes the accepted evidence; it does not trust a stored pass label.

For inspection after the canonical executions, the individual reporters are:

```sh
python3 tools/stage-qualification.py --cpu 12
python3 cores/cpu12/verification/report-frontend-experiments.py
python3 tools/finish-stage.py --cpu 12
```

The pinned CPU11/CPU12 build flow completes Verilator generation before
starting C++ compilation. `JOBS=1` is appropriate for memory-constrained
machines. Build caching is accepted only when the current source, manifest,
tool and build-input fingerprints agree. Exact commands, binary hashes, source
hashes and runner hashes accompany each canonical execution.

The machine-readable final certificates live under [evidence](evidence/).
The [stage verification specification](../verification.md) retains every
original obligation and its scope. Missing or stale runs, unresolved legal
cells, unobserved ordinary bins or hit illegal bins keep qualification open.
